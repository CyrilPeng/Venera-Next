"""Revision-bound translation batches and editorial candidates."""

import re
import unicodedata
from collections import Counter, defaultdict

from project import find_dialogue, identifier, language, page_at, require, scene_note, text
from providers import checked_glossary, identified_reply_rows, provider_payload, send


def target_language(project, value):
    wanted = language(value).lower()
    matches = {lang for page in project['pages'] for item in page['dialogues']
               for lang in item.get('translations', {}) if lang.lower() == wanted}
    require(len(matches) <= 1, 'Multiple spellings of this translation language exist; check the project first')
    return next(iter(matches), value)


def translation_history(item, lang):
    translations = item.get('translations', {})
    if lang in translations:
        return translations[lang]
    return next((history for key, history in translations.items() if key.lower() == lang.lower()), [])


def translation_state(item, lang):
    for record in reversed(translation_history(item, lang)):
        if record['sourceRevision'] == item['revision']:
            return [record['batch'], 'kept' if record.get('dismissed') else record['approved']]
    return None


def current_translation(item, lang):
    for record in reversed(translation_history(item, lang)):
        if record['sourceRevision'] == item['revision'] and record['approved']:
            return record
    return None


def pending_candidates(item, lang):
    for record in reversed(translation_history(item, lang)):
        if record['sourceRevision'] != item['revision']:
            continue
        if record['approved']:
            return
        if record.get('dismissed'):
            continue
        yield record


def pending_translation(item, lang):
    return next(pending_candidates(item, lang), None)


def candidate_provider(batch, record):
    if record.get('supplemental'):
        return 'manual', None
    return batch.get('provider'), batch.get('model')


def review_stats(project):
    batches = project.get('batches', {})
    groups = {}
    for page in project['pages']:
        for item in page['dialogues']:
            for lang, history in item.get('translations', {}).items():
                pending = {record['batch'] for record in pending_candidates(item, lang)}
                for record in history:
                    if record['sourceRevision'] != item['revision'] or 'candidate' not in record:
                        continue
                    batch = batches.get(record['batch'], {})
                    provider, model = candidate_provider(batch, record)
                    if not model or not provider:
                        continue
                    compact = bool(batch.get('compactIds'))
                    notes = any('note' in row for row in batch['items'])
                    key = (provider, model, lang, compact, notes)
                    if key not in groups:
                        groups[key] = dict(provider=provider, model=model, target=lang, compact=compact,
                                           withNotes=notes, unchanged=0, edited=0, notSelected=0, pending=0)
                    if record['approved']:
                        outcome = 'unchanged' if record['candidate'] == record['text'] else 'edited'
                    else:
                        outcome = 'pending' if record['batch'] in pending else 'notSelected'
                    groups[key][outcome] += 1
    return list(groups.values())


def review_hints(source, candidate, glossary, *, source_lang='', target_lang=''):
    def normalize(value):
        return unicodedata.normalize('NFKC', value).replace('萬', '万').replace('億', '亿')

    original, translated = normalize(source), normalize(candidate)
    number = r'(\d+(?:[.,]\d+)*)\s*([万亿%]?)'

    hints = []
    if source.strip() == candidate.strip():
        hints.append('译文与原文相同')
    if Counter(re.findall(number, original)) != Counter(re.findall(number, translated)):
        hints.append('数字或单位表达变化')
    japanese_to_chinese = (source_lang.lower().split('-')[0] in ('ja', 'jpn') and
                           target_lang.lower().split('-')[0] in ('zh', 'zho', 'cmn'))
    if japanese_to_chinese:
        amount = r'(?<!\d)(\d+(?:[.,]\d+)*)\s*(?:([百千万亿兆])\s*)?'
        yen = Counter(re.findall(amount + '円', original))
        if yen:
            if yen != Counter(re.findall(amount + '(?:日[元圆圓币幣]|JPY)', translated, re.IGNORECASE)):
                hints.append('核对日元金额和币种')
            if '我' in translated and not re.search('私|僕|俺|わたし|あたし|おれ|ぼく|ワタシ|オレ|ボク', original):
                hints.append('原文金额句未明说“我”，请核对人物')
        prohibition = r'[てで]は(?:いけ|なら)(?:ない|ません)|(?:[うくぐすつぬぶむる]な|ないで)(?:と|って)(?:言|い[っうわ]|命じ|頼)'
        if re.search(prohibition, original) and not re.search('[不别別勿莫禁甭休忌没沒毋无無未]|避免|阻止', translated):
            hints.append('核对原文的禁止语气是否保留')
        permission = r'[さら]せて(?:ください|下さい|くれ(?:[!！。…\s]|$))'
        if re.search(permission, original) and not re.search('允[许許]|[准準]許|准许|[让讓由给給]我|准我|容我', translated):
            hints.append('核对是在请求允许自己做，还是请对方做')
        foreign = set(re.findall(r'[A-Za-z]{4,}', translated))
        if any(word not in original and not word.isupper() and not any(word in value for value in glossary.values())
               for word in foreign):
            hints.append('核对译文中额外的英文单词')
    mentioned = {value for term, value in glossary.items() if term in source}
    extra_names = set()
    for term, preferred in glossary.items():
        if term in source and preferred not in candidate:
            hints.append(f'核对术语：{term} → {preferred}')
        elif (japanese_to_chinese and re.fullmatch('.+(?:先生|さん|様)', term) and
              re.sub('(?:先生|さん|様)$', '', term) not in source and preferred in candidate and
              len(preferred) >= 3 and preferred not in mentioned and preferred not in extra_names):
            hints.append(f'原句未出现「{term}」，请核对新增称谓「{preferred}」')
            extra_names.add(preferred)
    if (japanese_to_chinese and not extra_names and not mentioned and
            re.fullmatch(r'[\u3040-\u30ff\W]*先生\W*', original) and
            re.search(r'[\u3400-\u9fff]{2}(?:医生|醫生|醫師|医师|老师|老師|先生)', translated)):
        hints.append('请对照画面核对“先生”的称呼，避免把招呼语当作姓名')
    return hints


def candidate_hints(project, item, candidate):
    batch = project['batches'][candidate['batch']]
    return review_hints(item['text'], candidate['candidate'], batch['glossary'],
                        source_lang=batch['source'], target_lang=batch['target'])


def translation_context(pages, index, first, last, target, limit):
    page = pages[index]

    def neighbors(position, step):
        rows = []
        for number in (index, index + step):
            if not 0 <= number < len(pages) or pages[number]['sourceLanguage'] != page['sourceLanguage']:
                break
            items = pages[number]['dialogues']
            if number != index:
                position = len(items) - 1 if step < 0 else 0
            while 0 <= position < len(items):
                item = items[position]
                if item['reviewed']:
                    row = {'source': item['text'][:256]}
                    previous = current_translation(item, target)
                    if previous:
                        row['translation'] = previous['text'][:256]
                    rows.append(row)
                    if len(rows) == limit:
                        return rows
                position += step
        return rows

    return dict(before=neighbors(first - 1, -1)[::-1], after=neighbors(last + 1, 1))


def translation_gaps(project, pages):
    failures = defaultdict(list)
    sources = {page['id']: page['sourceLanguage'] for page in pages}
    for batch in project.get('batches', {}).values():
        if not batch.get('issues') or sources.get(batch['page']) != batch['source']:
            continue
        for row in batch['items']:
            key = row['id']
            if key in batch['issues']:
                failures[batch['page'], key].append((batch['target'], row, batch.get('baseline', {}).get(key), batch['issues'][key]))
    gaps = {}
    for page in pages:
        inherited = {}
        for event in page.get('lineage', []):
            targets = {}
            for old in event['old']:
                targets.update(inherited.pop(old['id'], {}))
                targets.update({lang.lower(): lang for lang, history in old.get('translations', {}).items() if history})
                for lang, _, _, _ in failures.get((page['id'], old['id']), ()):
                    targets[lang.lower()] = lang
            for key in event['new']:
                inherited[key] = targets
        for item in page['dialogues']:
            key = item['id']
            missing = {lower: (lang, 'restructured') for lower, lang in inherited.get(key, {}).items()
                       if lower != page['sourceLanguage'].lower() and translation_state(item, lang) is None}
            for lang, history in item.get('translations', {}).items():
                if history and translation_state(item, lang) is None:
                    missing[lang.lower()] = (lang, 'source-changed')
            for lang, row, baseline, issue in failures.get((page['id'], key), ()):
                state = translation_state(item, lang)
                if item['revision'] != row['revision'] or item['text'] != row['text']:
                    if state is None:
                        missing[lang.lower()] = (lang, 'source-changed')
                elif state == baseline:
                    missing[lang.lower()] = (lang, issue)
            if missing:
                gaps[key] = missing
    return gaps


def batch_positions(pending, batch_size, context):
    positions = []
    for position in pending:
        if len(positions) == batch_size or (context and positions and position != positions[-1] + 1):
            yield positions
            positions = []
        positions.append(position)
    if positions:
        yield positions


def prepare(project, target, *, number=None, dialogue_ids=None, glossary=None, redo=False, context=0,
            reviewed_only=False, batch_size=24, matching_terms=False, include_notes=False, gaps_only=False):
    target = target_language(project, target)
    require(not (redo and gaps_only), 'Choose either gap repair or retranslation')
    require(type(context) is int and 0 <= context <= 4, 'Context must be between 0 and 4 lines per side')
    require(type(batch_size) is int and 1 <= batch_size <= 24, 'Batch size must be between 1 and 24')
    glossary = checked_glossary({} if glossary is None else glossary)
    pages = [page_at(project, number)] if number is not None else project['pages']
    selection = None
    if dialogue_ids is not None:
        require(number is not None and isinstance(dialogue_ids, (list, tuple)) and dialogue_ids and
                all(isinstance(key, str) for key in dialogue_ids), 'Choose a page and at least one dialogue ID')
        selection = set(dialogue_ids)
        available = Counter(item['id'] for item in pages[0]['dialogues'])
        require(len(selection) == len(dialogue_ids) and all(available[key] == 1 for key in selection),
                'Missing, duplicate or ambiguous dialogue ID on this page')
    gaps = translation_gaps(project, pages)
    batches = []
    for index, page in enumerate(pages, start=number - 1 if number is not None else 0):
        if target.lower() == page['sourceLanguage'].lower():
            continue
        pending = []
        for position, item in enumerate(page['dialogues']):
            if selection is not None and item['id'] not in selection:
                continue
            if reviewed_only and not item['reviewed']:
                continue
            needs_repair = target.lower() in gaps.get(item['id'], {})
            if needs_repair or redo or (not gaps_only and translation_state(item, target) is None):
                pending.append(position)
        for positions in batch_positions(pending, batch_size, context):
            selected = [page['dialogues'][position] for position in positions]
            items = [{key: item[key] for key in ('id', 'revision', 'text')} for item in selected]
            if include_notes:
                for item, row in zip(selected, items, strict=True):
                    if note := scene_note(item):
                        row['note'] = note
            terms = glossary
            if matching_terms:
                terms = {term: value for term, value in glossary.items() if any(term in row['text'] for row in items)}
            batch = dict(batch=identifier(), page=page['id'], source=page['sourceLanguage'], target=target,
                         glossary=terms, items=items)
            if matching_terms:
                batch['matchingTerms'] = True
            baseline = {item['id']: state for item in selected if (state := translation_state(item, target)) is not None}
            if baseline:
                batch['baseline'] = baseline
            if context:
                batch['contextLimit'] = context
                batch['context'] = translation_context(project['pages'], index, positions[0], positions[-1], target, context)
            project.setdefault('batches', {})[batch['batch']] = batch
            batches.append(batch)
    return batches


def receive(project, reply):
    require(isinstance(reply, dict) and isinstance(reply.get('batch'), str), 'Expected one reply object with a batch ID')
    batch = project.get('batches', {}).get(reply.get('batch'))
    require(batch is not None and reply.get('target') == batch['target'], 'Unknown batch or wrong target language')
    target = target_language(project, batch['target'])
    rows = identified_reply_rows(reply.get('items'))
    counts = Counter(row['id'] for row in rows)
    sources = {item['id']: item for item in batch['items']}
    page = next((page for page in project['pages'] if page['id'] == batch['page']), None)
    require(page is not None, 'Translation page is missing')
    current = {item['id']: item for item in page['dialogues']}
    issues = {key: 'missing' for key in sources.keys() - counts.keys()}
    if len(rows) != len(reply['items']):
        issues[''] = 'unknown'
    accepted = set()
    for row in rows:
        key = row['id']
        if key not in sources:
            issues[key] = 'unknown'
        elif counts[key] != 1:
            issues[key] = 'duplicate'
        elif (key not in current or batch['source'] != page['sourceLanguage'] or
              sources[key]['text'] != current[key]['text'] or
              type(row.get('revision')) is not int or
              current[key]['revision'] != row['revision'] or sources[key]['revision'] != row['revision']):
            issues[key] = 'stale'
        else:
            try:
                content = text(row.get('text'))
            except ValueError:
                issues[key] = 'invalid-text'
                continue
            history = translation_history(current[key], target)
            previous = next((record for record in history if record['batch'] == batch['batch']), None)
            if previous and previous['candidate'] != content:
                issues[key] = 'conflicting-replay'
                continue
            if not previous:
                if translation_state(current[key], target) != batch.get('baseline', {}).get(key):
                    issues[key] = 'translation-changed'
                    continue
                if 'note' in sources[key] and sources[key]['note'] != scene_note(current[key]):
                    issues[key] = 'note-changed'
                    continue
                history = current[key].setdefault('translations', {}).setdefault(target, [])
                record = dict(batch=batch['batch'], candidate=content, text=content,
                              sourceRevision=row['revision'], approved=False)
                if 'issues' in batch and batch.get('model'):
                    record['supplemental'] = True
                history.append(record)
            accepted.add(key)
    if 'issues' in batch:
        batch['issues'] = {key: reason for key, reason in batch['issues'].items() if key not in accepted}
    else:
        batch['issues'] = issues
    return dict(accepted=len(accepted), issues=issues)


def approve(project, number, key, batch_id, correction=None):
    item = find_dialogue(page_at(project, number), key)
    batch = project.get('batches', {}).get(batch_id)
    require(batch is not None, 'Unknown batch')
    history = translation_history(item, batch['target'])
    record = next((record for record in history if record['batch'] == batch_id), None)
    require(record is not None, 'Candidate is missing')
    require(record['sourceRevision'] == item['revision'], 'Candidate belongs to an old source revision')
    if not record['approved']:
        candidates = list(pending_candidates(item, batch['target']))
        require(record in candidates, 'A newer review already closed this candidate')
        record['text'] = text(correction) if correction is not None else record['candidate']
        for other in candidates:
            if other is not record:
                other['dismissed'] = True
        record['approved'] = True
        history.remove(record)
        history.append(record)
    else:
        require(correction is None or correction == record['text'], 'Prepare a new revision to change an approved translation')


def keep_translation(project, number, key, latest_batch):
    item = find_dialogue(page_at(project, number), key)
    batch = project.get('batches', {}).get(latest_batch)
    require(batch is not None, 'Unknown batch')
    lang = batch['target']
    candidates = list(pending_candidates(item, lang))
    require(candidates and candidates[0]['batch'] == latest_batch, 'The latest pending candidate changed')
    require(current_translation(item, lang), 'No approved translation for this source revision')
    for candidate in candidates:
        candidate['dismissed'] = True


def confirm_manual_translation(project, number, key, target, content):
    page = page_at(project, number)
    item = find_dialogue(page, key)
    target = target_language(project, target)
    require(target.lower() != page['sourceLanguage'].lower(), 'Choose a different target language')
    require(not pending_translation(item, target), 'Review the pending translation first')
    content = text(content)
    current = current_translation(item, target)
    if current and current['text'] == content and target.lower() not in translation_gaps(project, [page]).get(key, {}):
        return False
    batch, = prepare(project, target, number=number, dialogue_ids=[key], redo=True)
    batch['provider'] = 'manual'
    receive(project, dict(batch=batch['batch'], target=target, items=[dict(batch['items'][0], text=content)]))
    approve(project, number, key, batch['batch'])
    return True


def review_sheet(project, target, *, all_candidates=False, hints_only=False):
    target = target_language(project, target)
    rows = []
    for number, page in enumerate(project['pages'], 1):
        for item in page['dialogues']:
            previous = current_translation(item, target)
            candidates = list(pending_candidates(item, target))
            if not all_candidates:
                candidates = candidates[:1]
            for candidate in candidates:
                row = dict(page=number, id=item['id'], revision=item['revision'], batch=candidate['batch'],
                           source=item['text'], previous=previous['text'] if previous else None,
                           candidate=candidate['candidate'], text=candidate['candidate'], confirm=False)
                if hints_only:
                    row['hints'] = candidate_hints(project, item, candidate)
                    if not row['hints']:
                        continue
                if all_candidates:
                    batch = project['batches'][candidate['batch']]
                    provider, model = candidate_provider(batch, candidate)
                    row.update(latestBatch=candidates[0]['batch'], provider=provider, model=model)
                rows.append(row)
    sheet = dict(workId=project['id'], target=target, items=rows)
    if all_candidates:
        sheet['allCandidates'] = True
    if hints_only:
        sheet['hintsOnly'] = True
    return sheet


def apply_review(project, sheet):
    require(isinstance(sheet, dict) and sheet.get('workId') == project['id'] and isinstance(sheet.get('items'), list),
            'Expected a review sheet for this work')
    all_candidates = sheet.get('allCandidates', False)
    hints_only = sheet.get('hintsOnly', False)
    require(type(all_candidates) is bool and type(hints_only) is bool, 'Invalid review mode')
    current = review_sheet(project, sheet.get('target'), all_candidates=all_candidates, hints_only=hints_only)
    require(sheet['target'] == current['target'], 'Review language changed')
    pending = {(row['id'], row['batch']): row for row in current['items']}
    decisions = []
    selected = set()
    for row in sheet['items']:
        require(isinstance(row, dict) and type(row.get('confirm')) is bool, 'Set confirm to true or false')
        if not row['confirm']:
            continue
        require(isinstance(row.get('id'), str) and isinstance(row.get('batch'), str), 'Invalid review dialogue or batch')
        key = (row['id'], row['batch'])
        expected = pending.pop(key, None)
        require(expected is not None and 'text' in row and type(row.get('page')) is int and type(row.get('revision')) is int and
                {**row, 'text': expected['text'], 'confirm': False} == expected,
                f'Stale, altered or duplicate review row: {row["id"]}')
        require(row['id'] not in selected, f'Multiple candidates selected for dialogue: {row["id"]}')
        selected.add(row['id'])
        decisions.append((row['page'], row['id'], row['batch'], text(row.get('text'))))
    for decision in decisions:
        approve(project, *decision)
    return len(decisions)
