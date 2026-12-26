import http.server
import json
import threading
import unittest
from unittest import mock

from exchange import encode
from project import apply_edit, new_dialogue, scene_note
from translation import (apply_review, approve, confirm_manual_translation, current_translation, keep_translation,
                         pending_candidates, prepare, provider_payload, receive, review_hints, review_sheet, send)


class TranslationTest(unittest.TestCase):
    def setUp(self):
        self.items = [new_dialogue(content, [1, 2, 10, 20], []) for content in ['入口', '山の下', '空', '鳥']]
        self.page = dict(id='p1', sourceLanguage='ja', image='001.png', sha256='a' * 64, size=[200, 300],
                         status='edited', dialogues=self.items, observations=[], lineage=[])
        self.project = dict(title='山路', pages=[self.page], source='/private/path', id='work')
        self.batch, = prepare(self.project, 'en', glossary={'山': 'mountain'})

    def reply(self, batch):
        return dict(batch=batch['batch'], target=batch['target'], items=[{**row, 'text': 'Translation ' + row['text']}
                    for row in reversed(batch['items'])])

    def test_reorder_missing_duplicate_unknown_and_changed_source(self):
        reply = self.reply(self.batch)
        first, second, third, fourth = [item['id'] for item in self.items]
        reply['items'].pop(2)
        reply['items'].extend([{**reply['items'][1]}, dict(id='unknown', revision=1, text='?')])
        apply_edit(self.page, dict(op='edit', id=fourth, text='小鳥'))
        result = receive(self.project, reply)
        self.assertEqual(result, dict(accepted=1, issues={second: 'missing', third: 'duplicate', fourth: 'stale', 'unknown': 'unknown'}))
        retry, = prepare(self.project, 'en')
        self.assertEqual([row['id'] for row in retry['items']], [second, third, fourth])
        self.assertEqual(receive(self.project, self.reply(retry)), dict(accepted=3, issues={}))
        approve(self.project, 1, first, self.batch['batch'], 'Entrance')
        self.assertEqual(current_translation(self.items[0], 'en')['text'], 'Entrance')
        apply_edit(self.page, dict(op='edit', id=first, text='入り口'))
        self.assertIsNone(current_translation(self.items[0], 'en'))
        with self.assertRaises(ValueError):
            approve(self.project, 1, first, self.batch['batch'])
        self.assertEqual(self.items[0]['translations']['en'][0]['text'], 'Entrance')

    def test_review_history_and_two_languages(self):
        item = self.items[0]
        for lang in ('en', 'zh'):
            batch, = prepare(self.project, lang)
            reply = self.reply(batch)
            receive(self.project, reply)
            receive(self.project, reply)
            self.assertIsNone(current_translation(item, lang))
            approve(self.project, 1, item['id'], batch['batch'], lang + ' one')
            retry, = prepare(self.project, lang, redo=True)
            receive(self.project, self.reply(retry))
            self.assertEqual(current_translation(item, lang)['text'], lang + ' one')
            approve(self.project, 1, item['id'], retry['batch'], lang + ' two')
            self.assertEqual([rec['text'] for rec in item['translations'][lang]], [lang + ' one', lang + ' two'])
        files = encode(self.project)
        layers = json.loads(files['book.pages.json'])['pages'][0]['layers']
        self.assertEqual(layers['en'], layers['zh'])
        self.assertEqual(layers['zh'], [item['id']])
        self.assertIn(b'zh two', files['book.acbf'])

    def test_partial_replays_only_clear_gaps_for_successful_repairs(self):
        reply = self.reply(self.batch)
        first, second, third, fourth = reversed(reply['items'])
        receive(self.project, dict(reply, items=[first, second]))
        approve(self.project, 1, first['id'], self.batch['batch'], 'Entrance')
        replay = dict(reply, items=[dict(first, text='conflict'), {}, third, fourth, fourth])
        result = receive(self.project, replay)
        self.assertEqual(result, dict(accepted=1, issues={first['id']: 'conflicting-replay', second['id']: 'missing',
                                                        fourth['id']: 'duplicate', '': 'unknown'}))
        self.assertEqual(self.batch['issues'], {fourth['id']: 'missing'})
        self.assertEqual(current_translation(self.items[0], 'en')['text'], 'Entrance')
        self.assertEqual([row['id'] for row in review_sheet(self.project, 'en')['items']], [second['id'], third['id']])
        receive(self.project, dict(reply, items=[fourth]))
        self.assertEqual(self.batch['issues'], {})
        self.assertEqual(receive(self.project, replay)['accepted'], 1)
        self.assertEqual(self.batch['issues'], {})
        self.assertEqual(prepare(self.project, 'en'), [])

    def test_unidentified_extra_rows_are_reported_even_when_no_translation_is_missing(self):
        reply = self.reply(self.batch)
        reply['items'].extend([None, dict(id=[]), dict(id=' '), dict(id='x' * 513)])
        self.assertEqual(receive(self.project, reply), dict(accepted=4, issues={'': 'unknown'}))
        self.assertEqual(prepare(self.project, 'en'), [])

    def test_all_candidates_can_choose_an_older_model_without_crossing_confirmation(self):
        item = self.items[0]
        older, = prepare(self.project, 'en', number=1, dialogue_ids=[item['id']], redo=True)
        receive(self.project, dict(batch=older['batch'], target='en',
                                   items=[dict(older['items'][0], text='older')]))
        newer, = prepare(self.project, 'en', number=1, dialogue_ids=[item['id']], redo=True)
        receive(self.project, dict(batch=newer['batch'], target='en',
                                   items=[dict(newer['items'][0], text='newer')]))
        all_rows = review_sheet(self.project, 'en', all_candidates=True)
        self.assertEqual([row['candidate'] for row in all_rows['items']], ['newer', 'older'])
        chosen = all_rows['items'][1]
        chosen['confirm'] = True
        self.assertEqual(apply_review(self.project, all_rows), 1)
        self.assertEqual(current_translation(item, 'en')['text'], 'older')
        self.assertEqual(list(pending_candidates(item, 'en')), [])
        with self.assertRaisesRegex(ValueError, 'newer review already closed'):
            approve(self.project, 1, item['id'], newer['batch'])

    def test_scene_note_is_revision_bound_and_only_sent_when_prepared(self):
        item = self.items[0]
        with self.assertRaisesRegex(ValueError, 'Review the original'):
            apply_edit(self.page, dict(op='note', id=item['id'], revision=1, text='unreviewed'))
        apply_edit(self.page, dict(op='edit', id=item['id']))
        apply_edit(self.page, dict(op='note', id=item['id'], revision=1, text='The nurse addresses the doctor.'))
        self.assertEqual(scene_note(item), 'The nurse addresses the doctor.')
        batch, = prepare(self.project, 'en', number=1, dialogue_ids=[item['id']], include_notes=True)
        self.assertEqual(batch['items'][0]['note'], scene_note(item))
        self.assertIn('The nurse addresses', provider_payload(batch, 'demo')['messages'][-1]['content'])
        apply_edit(self.page, dict(op='note', id=item['id'], revision=1, text='A family member addresses the doctor.'))
        report = receive(self.project, dict(batch=batch['batch'], target='en',
                                            items=[dict(batch['items'][0], text='wrong context')]))
        self.assertEqual(report['issues'], {item['id']: 'note-changed'})
        self.assertIsNone(scene_note(dict(item, revision=2)))
        self.assertNotIn(b'The nurse addresses', encode(self.project)['book.pages.json'])
        self.assertNotIn(b'A family member', encode(self.project)['book.pages.json'])

    def test_scene_note_cannot_reappear_by_restoring_an_old_box_or_restructuring(self):
        item = self.items[0]
        key = item['id']
        apply_edit(self.page, dict(op='edit', id=key))
        operation = dict(op='note', id=key, revision=1, text='private note')
        apply_edit(self.page, operation)
        original = item['area']
        apply_edit(self.page, dict(op='edit', id=key, area=[3, 4, 18, 29]))
        apply_edit(self.page, dict(op='edit', id=key, area=original))
        self.assertIsNone(scene_note(item))
        apply_edit(self.page, operation)
        apply_edit(self.page, dict(operation, text=''))
        self.assertIsNone(scene_note(item))
        apply_edit(self.page, operation)
        apply_edit(self.page, dict(op='split', id=key, parts=[dict(text='入', area=[1, 2, 5, 20]),
                                                             dict(text='口', area=[5, 2, 10, 20])]))
        self.assertFalse(any(scene_note(dialogue) for dialogue in self.page['dialogues']))
        self.assertNotIn(b'private note', encode(self.project)['book.pages.json'])

    def test_new_candidate_invalidates_both_kinds_of_older_sheets_before_any_write(self):
        receive(self.project, self.reply(self.batch))
        default = review_sheet(self.project, 'en')
        comparison = review_sheet(self.project, 'en', all_candidates=True)
        newer, = prepare(self.project, 'en', number=1, dialogue_ids=[self.items[1]['id']], redo=True)
        newer.update(provider='openai', model='second')
        receive(self.project, self.reply(newer))
        for sheet in (default, comparison):
            for row in sheet['items'][:2]:
                row['confirm'] = True
            with self.assertRaisesRegex(ValueError, 'Stale'):
                apply_review(self.project, sheet)
            self.assertTrue(all(current_translation(item, 'en') is None for item in self.items))
        current = review_sheet(self.project, 'en', all_candidates=True)
        self.assertEqual(current['items'][1]['model'], 'second')
        current['items'][1]['confirm'] = current['items'][2]['confirm'] = True
        with self.assertRaisesRegex(ValueError, 'Multiple candidates'):
            apply_review(self.project, current)
        current['items'][1]['batch'] = []
        with self.assertRaisesRegex(ValueError, 'Invalid review'):
            apply_review(self.project, current)

    def test_keep_previous_dismisses_alternatives_without_publishing_any_candidates(self):
        item = self.items[0]
        key = item['id']
        receive(self.project, self.reply(self.batch))
        with self.assertRaisesRegex(ValueError, 'No approved'):
            keep_translation(self.project, 1, key, self.batch['batch'])
        approve(self.project, 1, key, self.batch['batch'], 'Approved')
        earlier, = prepare(self.project, 'en', number=1, dialogue_ids=[key], redo=True)
        receive(self.project, self.reply(earlier))
        latest, = prepare(self.project, 'en', number=1, dialogue_ids=[key], redo=True)
        receive(self.project, self.reply(latest))
        with self.assertRaisesRegex(ValueError, 'latest pending'):
            keep_translation(self.project, 1, key, earlier['batch'])
        with self.assertRaises(ValueError):
            approve(self.project, 1, key, earlier['batch'], '')
        self.assertEqual(len(list(pending_candidates(item, 'en'))), 2)
        keep_translation(self.project, 1, key, latest['batch'])
        self.assertEqual(current_translation(item, 'en')['text'], 'Approved')
        self.assertFalse(list(pending_candidates(item, 'en')))
        self.assertFalse(prepare(self.project, 'en', number=1, dialogue_ids=[key]))
        self.assertNotIn(b'Translation', encode(self.project)['book.acbf'])

    def test_manual_revision_keeps_previous_text_and_respects_candidates_and_source_changes(self):
        item = self.items[0]
        key = item['id']
        with self.assertRaises(ValueError):
            confirm_manual_translation(self.project, 1, key, 'JA', 'same language')
        with self.assertRaises(ValueError):
            confirm_manual_translation(self.project, 1, key, 'en', '  ')
        self.assertTrue(confirm_manual_translation(self.project, 1, key, 'en', 'Entry'))
        self.assertFalse(confirm_manual_translation(self.project, 1, key, 'EN', 'Entry'))
        self.assertTrue(confirm_manual_translation(self.project, 1, key, 'EN', 'Entrance'))
        self.assertEqual([record['text'] for record in item['translations']['en']], ['Entry', 'Entrance'])
        self.assertEqual(current_translation(item, 'en')['text'], 'Entrance')
        self.assertEqual(prepare(self.project, 'en', number=1, dialogue_ids=[key]), [])
        batch, = prepare(self.project, 'en', number=1, dialogue_ids=[key], redo=True)
        receive(self.project, self.reply(batch))
        with self.assertRaisesRegex(ValueError, 'pending'):
            confirm_manual_translation(self.project, 1, key, 'en', 'New')
        self.assertEqual(len(review_sheet(self.project, 'en')['items']), 1)
        apply_edit(self.page, dict(op='edit', id=key, text='入り口'))
        self.assertIsNone(current_translation(item, 'en'))
        self.assertTrue(confirm_manual_translation(self.project, 1, key, 'en', 'Way in'))
        files = encode(self.project)
        published = json.loads(files['book.pages.json'])['pages'][0]['editorial']['dialogues'][0]['translations']['en']
        self.assertEqual([(row['sourceRevision'], row['text']) for row in published],
                         [(1, 'Entry'), (1, 'Entrance'), (2, 'Way in')])
        self.assertNotIn(b'manual', files['book.pages.json'])
        self.assertIn(b'Way in', files['book.acbf'])
        self.assertNotIn(b'Entrance', files['book.acbf'])

    def test_sheet_is_ordered_and_only_explicit_decisions_are_published(self):
        receive(self.project, self.reply(self.batch))
        sheet = review_sheet(self.project, 'en')
        self.assertEqual([row['source'] for row in sheet['items']], [item['text'] for item in self.items])
        self.assertEqual(apply_review(self.project, sheet), 0)
        sheet['items'][1].update(text='At the foot', confirm=True)
        self.assertEqual(apply_review(self.project, sheet), 1)
        self.assertEqual(current_translation(self.items[1], 'en')['text'], 'At the foot')
        self.assertIsNone(current_translation(self.items[0], 'en'))
        self.assertEqual(len(review_sheet(self.project, 'en')['items']), 3)
        retry, = prepare(self.project, 'en', redo=True)
        receive(self.project, self.reply(retry))
        fresh = review_sheet(self.project, 'en')
        self.assertEqual(fresh['items'][1]['previous'], 'At the foot')
        with self.assertRaises(ValueError):
            apply_review(self.project, sheet)
        self.assertEqual(current_translation(self.items[1], 'en')['text'], 'At the foot')

    def test_invalid_or_stale_review_rejects_all_selected_rows(self):
        receive(self.project, self.reply(self.batch))
        sheet = review_sheet(self.project, 'en')
        first, second = sheet['items'][:2]
        first['confirm'] = second['confirm'] = True
        for invalid in (first, {**second, 'source': 'other'}, {**second, 'confirm': 1}, {**second, 'text': ''}):
            with self.assertRaises(ValueError):
                apply_review(self.project, {**sheet, 'items': [first, invalid]})
        apply_edit(self.page, dict(op='edit', id=second['id'], text='changed'))
        with self.assertRaises(ValueError):
            apply_review(self.project, sheet)
        self.assertIsNone(current_translation(self.items[0], 'en'))

    def test_context_is_explicit_bounded_and_separate_from_translation_items(self):
        for item in self.items:
            item['reviewed'] = True
        receive(self.project, self.reply(self.batch))
        approve(self.project, 1, self.items[2]['id'], self.batch['batch'], 'Sky')
        self.project['pages'].extend([
            dict(id='p2', sourceLanguage='ja', dialogues=[new_dialogue('風', [1, 1, 2, 2], [], reviewed=True)]),
            dict(id='p3', sourceLanguage='ja', dialogues=[new_dialogue('未校对', [1, 1, 2, 2], []),
                                                         new_dialogue('雲', [1, 1, 2, 2], [], reviewed=True)]),
            dict(id='p4', sourceLanguage='ja', dialogues=[new_dialogue('遠い', [1, 1, 2, 2], [], reviewed=True)]),
        ])
        plain, = prepare(self.project, 'en', number=2)
        self.assertNotIn('context', plain)
        batch, = prepare(self.project, 'en', number=2, context=2)
        payload = json.loads(provider_payload(batch, 'model')['messages'][1]['content'])
        self.assertEqual(payload['context'], {'before': [{'source': '空', 'translation': 'Sky'}, {'source': '鳥'}],
                                              'after': [{'source': '雲'}]})
        self.assertEqual([row['text'] for row in payload['items']], ['風'])
        apply_edit(self.page, dict(op='edit', id=self.items[2]['id'], text='青空'))
        self.project['pages'][2]['sourceLanguage'] = 'zh'
        retry, = prepare(self.project, 'en', number=2, context=2)
        self.assertEqual(retry['context'], {'before': [{'source': '青空'}, {'source': '鳥'}], 'after': []})
        reply = self.reply(batch)
        reply['items'].append(dict(id=self.items[2]['id'], revision=1, text='Do not apply'))
        self.assertEqual(receive(self.project, reply)['issues'], {self.items[2]['id']: 'unknown'})
        with self.assertRaises(ValueError):
            prepare(self.project, 'en', context=5)

    def test_context_respects_batch_boundaries_on_dense_pages(self):
        self.page['dialogues'] = [new_dialogue(str(pos), [1, 1, 2, 2], [], reviewed=True) for pos in range(27)]
        first, second = prepare(self.project, 'zh', context=1)
        self.assertEqual(first['context'], {'before': [], 'after': [{'source': '24'}]})
        self.assertEqual(second['context'], {'before': [{'source': '23'}], 'after': []})

    def test_review_hints_prompt_for_numbers_and_glossary_without_substituting(self):
        terms = {'白鳥': '白鸟', '斉藤': '斋藤'}
        self.assertEqual(review_hints('白鳥に１００万円', '给白鸟 100 萬日元', terms), [])
        self.assertEqual(review_hints('白鳥に１００万円', '给白鹭10万日元', terms),
                         ['数字或单位表达变化', '核对术语：白鳥 → 白鸟'])
        self.assertEqual(review_hints('入口', '入口', terms), ['译文与原文相同'])
        self.assertEqual(prepare(self.project, 'JA'), [])

    def test_reminder_sheet_preserves_selection_and_rejects_outdated_or_modified_reasons(self):
        item = self.items[0]
        apply_edit(self.page, dict(op='edit', id=item['id'], text='２万円を渡した'))

        def translate(content):
            batch, = prepare(self.project, 'zh', number=1, dialogue_ids=[item['id']], redo=True)
            receive(self.project, dict(batch=batch['batch'], target='zh', items=[dict(batch['items'][0], text=content)]))
            return batch['batch']

        first = translate('给了2万美元')
        old = review_sheet(self.project, 'zh', hints_only=True)
        old['items'][0]['confirm'] = True
        latest = translate('给了2万日元')
        self.assertEqual(review_sheet(self.project, 'zh', hints_only=True)['items'], [])
        with self.assertRaisesRegex(ValueError, 'Stale'):
            apply_review(self.project, old)
        sheet = review_sheet(self.project, 'zh', hints_only=True, all_candidates=True)
        row, = sheet['items']
        self.assertEqual((row['batch'], row['latestBatch']), (first, latest))
        self.assertEqual(row['hints'], ['核对日元金额和币种'])
        self.assertFalse(row['confirm'])
        with self.assertRaisesRegex(ValueError, 'Stale'):
            apply_review(self.project, dict(sheet, items=[dict(row, confirm=True, hints=[])]))
        with self.assertRaisesRegex(ValueError, 'Invalid review mode'):
            apply_review(self.project, dict(sheet, hintsOnly=1))
        self.assertIsNone(current_translation(item, 'zh'))
        row.update(text='交了2万日元', confirm=True)
        self.assertEqual(apply_review(self.project, sheet), 1)
        self.assertEqual(current_translation(item, 'zh')['text'], '交了2万日元')
        self.assertNotIn(b'hints', encode(self.project)['book.pages.json'])

    def test_japanese_request_for_permission_is_distinct_from_asking_another_person_to_act(self):
        def hints(source, candidate, target='zh-Hans'):
            return review_hints(source, candidate, {}, source_lang='ja-JP', target_lang=target)

        for original in ('もう一度やらせてください', '調査を再開させて下さい！'):
            self.assertEqual(hints(original, '请再试一次'), ['核对是在请求允许自己做，还是请对方做'])
            self.assertEqual(hints(original, '请允许重新调查'), [])
            self.assertEqual(hints(original, '請讓我再試一次', 'zh-Hant'), [])
            self.assertEqual(hints(original, 'Please resume.', 'en'), [])
        self.assertEqual(hints('見せてください', '给我看看'), [])

    def test_japanese_honorifics_prompt_only_when_an_unmentioned_glossary_name_appears(self):
        terms = {'川上先生': '川上医生', '川上さん': '川上医生', '広田様': '广田先生'}

        def hints(source, candidate, target='zh-Hans'):
            return review_hints(source, candidate, terms, source_lang='ja', target_lang=target)

        self.assertEqual(hints('先生！', '川上医生！'), ['原句未出现「川上先生」，请核对新增称谓「川上医生」'])
        self.assertEqual(hints('そっち！', '广田先生！'), ['原句未出现「広田様」，请核对新增称谓「广田先生」'])
        self.assertEqual(hints('川上さん！', '川上医生！'), [])
        self.assertEqual(hints('川上!', '川上医生！'), [])
        self.assertEqual(hints('先生！', '川上医生！', 'en'), [])
        self.assertEqual(hints('ホラ先生！', '霍拉先生！'), ['请对照画面核对“先生”的称呼，避免把招呼语当作姓名'])
        self.assertEqual(hints('ホラ先生！', '喂，医生！'), [])
        self.assertEqual(hints('木下先生！', '木下医生！'), [])

    def test_japanese_review_flags_lost_currency_and_explicit_prohibitions_in_chinese_only(self):
        def hints(source, candidate, target='zh-Hans'):
            return review_hints(source, candidate, {}, source_lang='ja-JP', target_lang=target)

        for candidate in ['花了2万円', '花了2万', '花了2万美元']:
            self.assertEqual(hints('２万円かかった', candidate), ['核对日元金额和币种'])
        self.assertEqual(hints('２万円かかった', '花了 2 万日元'), [])
        self.assertEqual(hints('２万円を払った', '我付了2万日元'), ['原文金额句未明说“我”，请核对人物'])
        self.assertEqual(hints('僕が２万円を払った', '我付了2万日元'), [])
        self.assertEqual(hints('２万円を払った', '我付了2万日元', 'en'), [])
        self.assertEqual(hints('２万円かかった', '花了 2 萬日圓', 'zh-Hant'), [])
        self.assertEqual(hints('２万円かかった', 'It cost 2万円', 'en'), [])
        for source in ('入るなって言ったのに', '触ってはいけません', '行かないでと頼んだ'):
            self.assertEqual(hints(source, '他进来了'), ['核对原文的禁止语气是否保留'])
        self.assertEqual(hints('入るなって言ったのに', '明明说过别进去'), [])
        self.assertEqual(hints('入るなって言ったのに', 'I told you to stay out.', 'en'), [])
        self.assertEqual(hints('やるな……', '挺厉害嘛……'), [])
        self.assertEqual(hints('来ない', 'nobody 来了'), ['核对译文中额外的英文单词'])
        self.assertEqual(hints('メールで', '请用 Email'), ['核对译文中额外的英文单词'])
        self.assertEqual(hints('メアリー', 'Mary'), ['核对译文中额外的英文单词'])
        self.assertEqual(hints('携帯を見て', '看看手机上的 WIFI'), [])
        self.assertEqual(hints('Emailで', '请用 Email'), [])
        self.assertEqual(review_hints('メアリー', 'Mary', {'メアリー': 'Mary'},
                                      source_lang='ja', target_lang='zh-Hans'), [])

    def test_network_preview_authorization_and_text_only_exchange(self):
        captured = []
        expected = self.reply(self.batch)

        class Provider(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                captured.append(json.loads(self.rfile.read(int(self.headers['Content-Length']))))
                self.send_response(200)
                self.end_headers()
                self.wfile.write(json.dumps(dict(choices=[dict(message=dict(content=json.dumps(expected)))])).encode())

            def log_message(self, *args):
                pass

        with http.server.HTTPServer(('127.0.0.1', 0), Provider) as server:
            endpoint = f'http://127.0.0.1:{server.server_port}/v1/chat/completions'
            with self.assertRaises(ValueError):
                send(self.batch, endpoint, 'fixture', None)
            self.assertEqual(captured, [])
            worker = threading.Thread(target=server.handle_request, daemon=True)
            worker.start()
            with mock.patch.dict('os.environ', {'SUBTITLE_TRANSLATION_KEY': '', 'no_proxy': '127.0.0.1'}):
                reply, elapsed = send(self.batch, endpoint, 'fixture', endpoint)
            worker.join(2)
            self.assertGreaterEqual(elapsed, 0)
            self.assertEqual(reply, expected)
        payload = json.loads(captured[0]['messages'][1]['content'])
        self.assertEqual(set(payload), {'batch', 'source', 'target', 'glossary', 'items'})
        self.assertEqual(set(payload['items'][0]), {'id', 'revision', 'text'})
