"""Shared preview, validation and per-batch checkpoints for the CLI and editor."""

from copy import deepcopy
from itertools import groupby

from project import atomic_json, identifier, require
from providers import checked_timeout, provider_payload, request_headers, resolve_endpoint, send
from translation import batch_positions, prepare, receive, scene_note, target_language, translation_context, translation_state


def plan_translation(project, target, *, number=None, dialogue_ids=None, glossary=None, redo=False, context=0,
                     reviewed_only=True, batch_size=24, matching_terms=False, include_notes=False, gaps_only=False):
    snapshot = dict(project, batches=dict(project.get('batches', {})))
    return prepare(snapshot, target, number=number, dialogue_ids=dialogue_ids, glossary=glossary, redo=redo,
                   context=context, reviewed_only=reviewed_only, batch_size=batch_size, matching_terms=matching_terms,
                   include_notes=include_notes, gaps_only=gaps_only)


def request_fields(batch):
    return {key: batch[key] for key in ('batch', 'page', 'source', 'target', 'glossary', 'items', 'context') if key in batch}


def usage_summary(batches):
    measured = []
    saved = elapsed = 0
    for batch in batches:
        if 'issues' not in batch or not batch.get('model') or not batch.get('provider'):
            continue
        saved += 1
        elapsed += batch['elapsedMs']
        usage = batch.get('usage')
        if isinstance(usage, dict) and all(type(usage.get(key)) is int and usage[key] >= 0
                                           for key in ('inputTokens', 'outputTokens')):
            measured.append(usage)
    result = dict(savedBatches=saved, reportedBatches=len(measured), elapsedMs=elapsed)
    if measured:
        for key in ('inputTokens', 'outputTokens', 'cachedInputTokens', 'cacheWriteTokens', 'reasoningTokens'):
            if all(type(row.get(key)) is int and row[key] >= 0 for row in measured):
                result[key] = sum(row[key] for row in measured)
    return result


def usage_by_model(project):
    groups = {}
    for batch in project.get('batches', {}).values():
        if batch.get('model') and batch.get('provider') and 'issues' in batch:
            groups.setdefault((batch['provider'], batch['model']), []).append(batch)
    return [dict(provider=provider, model=model, **usage_summary(records))
            for (provider, model), records in groups.items()]


def pending_requests(project, requests):
    require(isinstance(requests, list), 'Expected a request array from prepare')
    pending = []
    seen = set()
    for entry in requests:
        require(isinstance(entry, dict) and isinstance(entry.get('batch'), str), 'Invalid request entry')
        key = entry['batch']
        stored = project.get('batches', {}).get(key)
        require(stored is not None and key not in seen, 'Unknown or duplicate batch')
        seen.add(key)
        require(request_fields(stored) == entry, 'Request differs from the prepared batch')
        if 'issues' not in stored:
            pending.append(stored)
    return pending


def _row_change(batch, row, item):
    if item is None or item['revision'] != row['revision'] or item['text'] != row['text']:
        return 'source-changed'
    if translation_state(item, batch['target']) != batch.get('baseline', {}).get(row['id']):
        return 'translation-changed'
    if 'note' in row and row['note'] != scene_note(item):
        return 'note-changed'
    return None


def _remaining_batch(batch, rows, *, received=False):
    if not received and rows == batch['items']:
        return batch
    remaining = dict(request_fields(batch), batch=identifier(), items=rows)
    for key in ('matchingTerms', 'contextLimit'):
        if key in batch:
            remaining[key] = batch[key]
    baseline = batch.get('baseline', {})
    kept = {row['id']: baseline[row['id']] for row in rows if row['id'] in baseline}
    if kept:
        remaining['baseline'] = kept
    if batch.get('matchingTerms'):
        remaining['glossary'] = {term: value for term, value in batch['glossary'].items()
                                 if any(term in row['text'] for row in rows)}
    return remaining


def resume_translation(project, *, skipped=None, include_notes=True):
    pages = {page['id']: (number, page) for number, page in enumerate(project['pages'], 1)}
    ordered = []
    for batch in deepcopy(project.get('translationQueue', [])):
        number, page = pages.get(batch['page'], (None, None))
        stored = project.get('batches', {}).get(batch['batch'])
        received = stored is not None and 'issues' in stored
        require(stored is None or stored == batch or (received and request_fields(stored) == request_fields(batch)),
                'Batch changed')
        dialogues = page['dialogues'] if page and page['sourceLanguage'] == batch['source'] else []
        positions = {item['id']: index for index, item in enumerate(dialogues)}
        restructured = {old['id'] for event in page.get('lineage', []) for old in event['old']} if page else set()
        for row in batch['items']:
            position = positions.get(row['id'])
            item = dialogues[position] if position is not None else None
            issue = stored['issues'].get(row['id']) if received else None
            if received and issue not in ('missing', 'duplicate', 'invalid-text', 'stale'):
                reason = issue or 'received'
            elif item is None and row['id'] in restructured:
                reason = 'restructured'
            else:
                reason = _row_change(batch, row, item)
            if not reason:
                if not include_notes and 'note' in row:
                    row = {key: value for key, value in row.items() if key != 'note'}
                ordered.append((number, position, batch, received, row))
            elif skipped is not None:
                skipped.append(dict(page=number, id=row['id'], reason=reason))
    ordered.sort(key=lambda entry: entry[:2])
    batches = []
    for _, run in groupby(ordered, key=lambda entry: entry[2]['batch']):
        entries = list(run)
        _, _, batch, received, _ = entries[0]
        rows = {position: row for _, position, _, _, row in entries}
        require(len(rows) == len(entries), 'Duplicate dialogue in translation job')
        for selected in batch_positions(rows, 24, context='context' in batch):
            remaining = _remaining_batch(batch, [rows[position] for position in selected], received=received)
            batches.append(remaining)
    validate_batches(project, batches, refresh_context=True)
    return batches


def validate_batches(project, batches, *, refresh_context=False):
    pages = project['pages']
    numbers = {page['id']: index for index, page in enumerate(pages)}
    require(len(numbers) == len(pages), 'Ambiguous page ID')
    for target in {batch['target'] for batch in batches}:
        target_language(project, target)
    seen = set()
    batch_ids = set()
    for batch in batches:
        require(batch['batch'] not in batch_ids, 'Duplicate batch in translation job')
        batch_ids.add(batch['batch'])
        stored = project.get('batches', {}).get(batch['batch'])
        require(stored is None or (stored == batch and 'issues' not in stored), 'Batch changed or already received')
        number = numbers.get(batch['page'])
        require(number is not None and pages[number]['sourceLanguage'] == batch['source'], 'Source page or language changed')
        dialogues = pages[number]['dialogues']
        positions = {item['id']: index for index, item in enumerate(dialogues)}
        require(len(positions) == len(dialogues), 'Ambiguous dialogue ID')
        selected = []
        for row in batch['items']:
            key = (batch['target'].lower(), row['id'])
            require(key not in seen, 'Duplicate dialogue in translation job')
            seen.add(key)
            position = positions.get(row['id'])
            item = dialogues[position] if position is not None else None
            reason = _row_change(batch, row, item)
            require(reason != 'source-changed' and (not selected or selected[-1] < position),
                    f'Source changed on page {number + 1}. Prepare a new translation batch.')
            require(reason != 'translation-changed',
                    f'Translation changed on page {number + 1}. Prepare a new batch to avoid duplicate charges.')
            require(reason != 'note-changed', f'Scene note changed on page {number + 1}. Prepare a new batch.')
            selected.append(position)
        require(selected, 'Empty translation batch')
        if 'context' in batch:
            changed = f'Context changed on page {number + 1}. Prepare a new translation batch.'
            require(selected[-1] - selected[0] + 1 == len(selected), changed)
            context = batch['context']
            limit = batch.get('contextLimit', max(1, len(context['before']), len(context['after'])))
            require(type(limit) is int and 1 <= limit <= 4, 'Invalid translation context limit')
            updated = translation_context(pages, number, selected[0], selected[-1], batch['target'], limit)
            if context != updated:
                require(refresh_context, changed)
                batch.update(batch=identifier(), context=updated)
    return numbers


def _save_checkpoint(project, project_path, checkpoint, *, queue=None, compact=False):
    if queue is not None:
        checkpoint.pop('translationQueue', None)
        checkpoint.pop('translationQueueCompact', None)
        if queue:
            checkpoint['translationQueue'] = queue
            if compact:
                checkpoint['translationQueueCompact'] = True
    atomic_json(project_path, checkpoint)
    project.update(checkpoint)
    for key in ('translationQueue', 'translationQueueCompact'):
        if key not in checkpoint:
            project.pop(key, None)


def clear_translation_queue(project, project_path):
    _save_checkpoint(project, project_path, dict(project), queue=[])


def run_translation(project, project_path, batches, *, provider, endpoint, model, allowed, api_key,
                    on_progress=None, cancelled=None, remember=False, compact=False, timeout=90):
    require(allowed == resolve_endpoint(provider, model, endpoint), 'Authorize the exact URL shown in the preview')
    checked_timeout(timeout)
    request_headers(provider, api_key)
    numbers = validate_batches(project, batches)
    for batch in batches:
        provider_payload(batch, model, provider, compact=compact)
    if remember and batches:
        batches = deepcopy(batches)
        _save_checkpoint(project, project_path, dict(project), queue=batches, compact=compact)
    done = accepted = issues = 0
    total = len(batches)
    for batch in batches:
        if cancelled and cancelled():
            break
        number = numbers[batch['page']]
        usage = {}
        try:
            reply, elapsed = send(batch, endpoint, model, allowed, provider=provider, api_key=api_key, usage=usage,
                                  compact=compact, timeout=timeout)
            pages = list(project['pages'])
            pages[number] = deepcopy(pages[number])
            saved = dict(batch, elapsedMs=elapsed, provider=provider, model=model)
            if compact:
                saved['compactIds'] = True
            if usage:
                saved['usage'] = usage
            checkpoint = dict(project, pages=pages, batches={**project.get('batches', {}), batch['batch']: saved})
            report = receive(checkpoint, reply)
            remaining = None
            if remember:
                remaining = batches[done + 1:]
                retry_rows = [row for row in batch['items'] if row['id'] in report['issues']]
                if retry_rows:
                    remaining.insert(0, _remaining_batch(batch, retry_rows, received=True))
            if not report['accepted']:
                if remember:
                    _save_checkpoint(project, project_path, dict(project), queue=remaining, compact=compact)
                reasons = ', '.join(sorted(set(report['issues'].values())))
                raise ValueError(f'No usable translations ({reasons}). Check the reply format and retry.')
            _save_checkpoint(project, project_path, checkpoint, queue=remaining, compact=compact)
        except (ValueError, OSError) as error:
            extra = ''
            if usage:
                extra = f' (not saved: {usage["inputTokens"]} input / {usage["outputTokens"]} output tokens)'
            raise ValueError(f'Batch {done + 1}/{total}, page {number + 1}: {error} ({done} saved){extra}') from error
        done += 1
        accepted += report['accepted']
        issues += len(report['issues'])
        if on_progress:
            on_progress(done, total, accepted, issues)
        if report['issues']:
            return dict(done=done, total=total, accepted=accepted, issues=issues, stopped=True)
    return dict(done=done, total=total, accepted=accepted, issues=issues, stopped=done < total)
