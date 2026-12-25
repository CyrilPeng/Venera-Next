import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from copy import deepcopy
from pathlib import Path
from unittest import mock

from author import arguments, run
from exchange import encode
from project import apply_edit, atomic_json, new_dialogue, read_json
from providers import KEY_ENV, resolve_endpoint
from providers import provider_payload
from translation import (approve, confirm_manual_translation, current_translation, pending_translation,
                         prepare, receive, review_sheet, translation_gaps)
from translation_jobs import (clear_translation_queue, pending_requests, plan_translation, request_fields,
                              resume_translation, run_translation)


class TranslationJobTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / 'project.json'
        self.requests = Path(folder.name) / 'requests.json'
        pages = []
        for number in range(1, 4):
            items = [new_dialogue(word + str(number), [2, 3, 15, 40], [], reviewed=word == '駅') for word in ('駅', '風')]
            pages.append(dict(id=f'p{number}', image=f'private/{number}.png', size=[24, 64], sha256=str(number) * 64,
                              sourceLanguage='ja', status='edited', dialogues=items, observations=[], lineage=[]))
        self.project = dict(version=1, title='Chapter', id='book', source='/private', pages=pages)
        atomic_json(self.path, self.project)
        self.service = dict(provider='responses', model='demo', api_key='unit-test-key',
                            endpoint='http://127.0.0.1:4040/v1/responses', allowed='http://127.0.0.1:4040/v1/responses')

    @staticmethod
    def reply(batch, *args, **kwargs):
        return dict(batch=batch['batch'], target=batch['target'],
                    items=[dict(row, text='候选-' + row['text']) for row in batch['items']]), 12

    def cli(self, *args):
        output, errors = io.StringIO(), io.StringIO()
        with mock.patch.object(sys, 'argv', ['author.py', str(self.path), *args]), redirect_stdout(output), redirect_stderr(errors):
            status = run(arguments())
        return status, output.getvalue(), errors.getvalue()

    def test_preview_is_read_only_and_validates_authorization_and_all_sources_before_sending(self):
        before = deepcopy(self.project)
        batches = plan_translation(self.project, 'zh-Hans', context=2)
        self.assertEqual(self.project, before)
        self.assertEqual([row['text'] for batch in batches for row in batch['items']], ['駅1', '駅2', '駅3'])
        self.assertEqual(batches[1]['context'], {'before': [{'source': '駅1'}], 'after': [{'source': '駅3'}]})
        with mock.patch('translation_jobs.send') as post:
            with self.assertRaisesRegex(ValueError, 'exact URL'):
                run_translation(self.project, self.path, batches, **dict(self.service, allowed='http://localhost'))
            changed = deepcopy(self.project)
            changed['pages'][2]['dialogues'][0]['text'] = 'changed'
            with self.assertRaisesRegex(ValueError, 'Context changed'):
                run_translation(changed, self.path, batches, **self.service)
            apply_edit(self.project['pages'][2], dict(op='edit', id=batches[2]['items'][0]['id'], text='new'))
            with self.assertRaisesRegex(ValueError, 'Source changed'):
                run_translation(self.project, self.path, [batches[0], batches[2]], **self.service)
            post.assert_not_called()
        self.assertEqual(read_json(self.path), before)

    def test_prepared_context_rejects_a_new_line_between_original_targets(self):
        self.cli('prepare', 'en', str(self.requests), '--page', '2', '--context', '1')
        project = read_json(self.path)
        page = project['pages'][1]
        first, second = page['dialogues']
        apply_edit(page, dict(op='add', text='bridge', area=[3, 4, 14, 27]))
        inserted = page['dialogues'][-1]
        apply_edit(page, dict(op='order', ids=[first['id'], inserted['id'], second['id']]))
        atomic_json(self.path, project)
        url = self.service['endpoint']
        options = ['send-file', str(self.requests), '--endpoint', url, '--model', 'demo', '--no-key']
        with mock.patch('translation_jobs.send') as post:
            with self.assertRaisesRegex(ValueError, 'Context changed on page 2'):
                self.cli(*options)
            with self.assertRaisesRegex(ValueError, 'Context changed on page 2'):
                self.cli(*options, '--allow-endpoint', url)
            post.assert_not_called()
        self.assertEqual(read_json(self.path), project)

    def test_cancel_between_batches_and_resume_does_not_publish_candidates_or_project_secrets(self):
        before = encode(self.project)
        batches = plan_translation(self.project, 'zh', context=1)
        progress = []
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            report = run_translation(self.project, self.path, batches, **self.service,
                                     on_progress=lambda *counts: progress.append(counts), cancelled=lambda: bool(progress))
            self.assertEqual(report, dict(done=1, total=3, accepted=1, issues=0, stopped=True))
            self.assertEqual(progress, [(1, 3, 1, 0)])
            restored = read_json(self.path)
            self.assertEqual(restored, self.project)
            pending = plan_translation(restored, 'zh', context=1)
            self.assertEqual([batch['page'] for batch in pending], ['p2', 'p3'])
            report = run_translation(restored, self.path, pending, **self.service)
            self.assertFalse(report['stopped'])
            self.assertEqual(post.call_count, 3)
        self.assertEqual(encode(restored), before)
        self.assertEqual(len(review_sheet(restored, 'zh')['items']), 3)
        saved = self.path.read_text(encoding='utf-8')
        for private in ('unit-test-key', self.service['endpoint']):
            self.assertNotIn(private, saved)
        for batch in restored['batches'].values():
            self.assertEqual((batch['provider'], batch['model'], batch['elapsedMs']), ('responses', 'demo', 12))

    def test_failed_checkpoint_keeps_the_last_success_in_memory_and_on_disk(self):
        batches = plan_translation(self.project, 'zh')

        def save(path, value):
            if len(value['batches']) == 2:
                raise OSError('disk full')
            atomic_json(path, value)

        with mock.patch('translation_jobs.send', side_effect=self.reply) as post, mock.patch('translation_jobs.atomic_json', save):
            with self.assertRaisesRegex(ValueError, 'page 2: disk full'):
                run_translation(self.project, self.path, batches, **self.service)
            self.assertEqual(post.call_count, 2)
        self.assertEqual(self.project, read_json(self.path))
        self.assertEqual(len(self.project['batches']), 1)
        self.assertEqual(len(review_sheet(self.project, 'zh')['items']), 1)

    def test_repeated_requests_and_replies_cannot_overwrite_a_confirmed_translation(self):
        batch, = plan_translation(self.project, 'en', number=1)
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(self.project, self.path, [batch], **self.service)
            item = self.project['pages'][0]['dialogues'][0]
            approve(self.project, 1, item['id'], batch['batch'], 'Station')
            self.assertIsNone(pending_translation(item, 'en'))
            with self.assertRaisesRegex(ValueError, 'already received'):
                run_translation(self.project, self.path, [batch], **self.service)
            other = plan_translation(self.project, 'en', number=1, redo=True)
            run_translation(self.project, self.path, other, **self.service)
            self.assertEqual(post.call_count, 2)
        new_item = self.project['pages'][0]['dialogues'][0]
        self.assertEqual(current_translation(new_item, 'en')['text'], 'Station')
        self.assertEqual(pending_translation(new_item, 'en')['batch'], other[0]['batch'])
        approve(self.project, 1, new_item['id'], other[0]['batch'], 'New station')
        self.assertIsNone(pending_translation(new_item, 'en'))
        self.assertEqual(len(new_item['translations']['en']), 2)

    def test_prepared_file_must_match_project_filters_finished_batches_and_stops_on_error(self):
        self.cli('prepare', 'zh-Hans', str(self.requests), '--reviewed-only', '--context', '1')
        requests = read_json(self.requests)
        project = read_json(self.path)
        for changed in ([*requests, requests[-1]], [dict(requests[0], target='en')], [dict(requests[0], batch='other')]):
            with self.assertRaises(ValueError):
                pending_requests(project, changed)
        options = ['send-file', str(self.requests), '--provider', 'gemini', '--model', 'demo', '--key-env', 'UNIT_TEST_KEY']
        url = 'https://generativelanguage.googleapis.com/v1beta/models/demo:generateContent'
        with mock.patch.dict('os.environ', {'UNIT_TEST_KEY': 'unit-test-key'}), mock.patch('translation_jobs.send') as post:
            status, preview, errors = self.cli(*options)
            self.assertEqual(status, 0)
            self.assertEqual(preview.count(url), 3)
            self.assertNotIn('/private', preview)
            self.assertNotIn('unit-test-key', preview + errors)
            self.assertEqual(read_json(self.path), project)
            with self.assertRaises(ValueError):
                self.cli(*options, '--allow-endpoint', url + '/')
            post.assert_not_called()
            post.side_effect = [self.reply(requests[0]), ValueError('HTTP 503')]
            with self.assertRaisesRegex(ValueError, 'page 2: HTTP 503'):
                self.cli(*options, '--allow-endpoint', url)
            self.assertEqual(post.call_count, 2)
            self.assertEqual(post.call_args.kwargs['api_key'], 'unit-test-key')
            post.side_effect = self.reply
            status, result, errors = self.cli(*options, '--allow-endpoint', url)
            self.assertEqual((status, json.loads(result)['done']), (0, 2))
            self.assertIn('Skipped 1', errors)
            self.assertEqual([call.args[0]['page'] for call in post.call_args_list], ['p1', 'p2', 'p2', 'p3'])
            self.assertNotIn('unit-test-key', self.path.read_text(encoding='utf-8'))
            self.cli(*options, '--allow-endpoint', url)
            self.assertEqual(post.call_count, 4)

    def test_review_stats_only_count_model_candidates_on_current_sources_without_disclosing_text(self):
        page = self.project['pages'][0]
        first, second = page['dialogues']
        apply_edit(page, dict(op='edit', id=second['id']))
        apply_edit(page, dict(op='note', id=first['id'], revision=1, text='private note'))
        confirm_manual_translation(self.project, 1, first['id'], 'zh', '手工译文')
        with mock.patch('translation_jobs.send', side_effect=self.reply):
            regular = plan_translation(self.project, 'en', number=1)
            run_translation(self.project, self.path, regular, **self.service)
            approve(self.project, 1, first['id'], regular[0]['batch'])
            alternate = plan_translation(self.project, 'en', number=1, redo=True, include_notes=True)
            run_translation(self.project, self.path, alternate, **self.service, compact=True)
        approve(self.project, 1, second['id'], alternate[0]['batch'], 'Edited text')
        atomic_json(self.path, self.project)
        expected = dict(provider='responses', model='demo', target='en', compact=False, withNotes=False,
                        unchanged=1, edited=0, notSelected=1, pending=0)
        compact = dict(expected, compact=True, withNotes=True, unchanged=0, edited=1, notSelected=0, pending=1)
        with mock.patch('translation_jobs.send', side_effect=AssertionError):
            status, output, _ = self.cli('review-stats')
            self.assertEqual(status, 0)
            self.assertEqual(json.loads(output), [expected, compact])
            self.assertEqual(self.project, read_json(self.path))
            self.cli('approve', '1', first['id'], alternate[0]['batch'], '--keep-previous')
            self.assertEqual(json.loads(self.cli('review-stats')[1])[1], dict(compact, pending=0, notSelected=1))
            restored = read_json(self.path)
            apply_edit(restored['pages'][0], dict(op='edit', id=second['id'], text='source change'))
            atomic_json(self.path, restored)
            self.assertEqual(json.loads(self.cli('review-stats')[1]), [dict(expected, notSelected=0),
                                                                       dict(compact, pending=0, edited=0, notSelected=1)])

    def test_manual_supplement_after_partial_model_reply_is_not_counted_as_model_output(self):
        batches = plan_translation(self.project, 'zh', number=1, reviewed_only=False)
        batch, = batches
        reply, elapsed = self.reply(batch)
        missing = reply['items'].pop()
        with mock.patch('translation_jobs.send', return_value=(reply, elapsed)):
            result = run_translation(self.project, self.path, batches, **self.service)
        self.assertEqual((result['accepted'], result['issues']), (1, 1))
        manual = self.path.parent / 'manual.json'
        atomic_json(manual, dict(reply, items=[*reply['items'], dict(missing, text='手工补回')]))
        self.assertEqual(self.cli('receive', str(manual))[0], 0)
        restored = read_json(self.path)
        first, second = review_sheet(restored, 'zh', all_candidates=True)['items']
        self.assertEqual((first['provider'], first['model']), ('responses', 'demo'))
        self.assertEqual((second['provider'], second['model']), ('manual', None))
        self.cli('approve', '1', missing['id'], batch['batch'])
        stats, = json.loads(self.cli('review-stats')[1])
        self.assertEqual((stats['unchanged'], stats['pending']), (0, 1))
        self.assertNotIn(b'supplemental', encode(read_json(self.path))['book.pages.json'])

    def test_resume_interleaved_old_batches_follows_current_page_order_and_keeps_only_matching_terms(self):
        page = self.project['pages'][0]
        for content in ('森', '空'):
            apply_edit(page, dict(op='add', text=content, area=[2, 3, 8, 15]))
        entries = page['dialogues']
        terms = {item['text']: 'translated ' + item['text'] for item in entries}
        original = plan_translation(self.project, 'en', number=1, reviewed_only=False, batch_size=2,
                                    matching_terms=True, glossary=terms)
        self.project['translationQueue'] = deepcopy(original)
        reordered = [entries[pos]['id'] for pos in (0, 2, 1, 3)]
        apply_edit(page, dict(op='order', ids=reordered))
        remaining = resume_translation(self.project)
        self.assertEqual([row['id'] for batch in remaining for row in batch['items']], reordered)
        self.assertEqual(len(remaining), 4)
        for batch in remaining:
            row, = batch['items']
            self.assertEqual(batch['glossary'], {row['text']: terms[row['text']]})
        self.assertEqual(self.project['translationQueue'], original)

    def test_invalid_key_or_ambiguous_legacy_language_cannot_replace_saved_queue_or_send(self):
        self.project['translationQueue'] = plan_translation(self.project, 'fr')
        batches = plan_translation(self.project, 'en', number=1)
        before = deepcopy(self.project)
        with mock.patch('translation_jobs.send') as send, mock.patch('translation_jobs.atomic_json') as save:
            with self.assertRaisesRegex(ValueError, 'API key format'):
                run_translation(self.project, self.path, batches, **dict(self.service, api_key='invalid key'), remember=True)
            self.assertEqual(self.project, before)
            for page, spelling in zip(self.project['pages'][1:], ['en', 'EN']):
                page['dialogues'][0]['translations'] = {spelling: []}
            with self.assertRaisesRegex(ValueError, 'Multiple spellings'):
                run_translation(self.project, self.path, batches, **self.service, remember=True)
            send.assert_not_called()
            save.assert_not_called()
            self.assertEqual(self.project['translationQueue'], before['translationQueue'])

    def test_send_file_stops_on_partial_reply_and_resumes_only_unreceived_batches(self):
        self.cli('prepare', 'en', str(self.requests))
        first, second, third = read_json(self.requests)
        reply, elapsed = self.reply(first)
        missed = reply['items'].pop()
        url = self.service['endpoint']
        options = ['send-file', str(self.requests), '--model', 'demo', '--endpoint', url, '--allow-endpoint', url, '--no-key']
        with mock.patch('translation_jobs.send', return_value=(reply, elapsed)) as post:
            status, summary, _ = self.cli(*options)
            post.assert_called_once()
            self.assertEqual(status, 1)
            self.assertEqual(json.loads(summary), dict(done=1, total=3, accepted=1, issues=1, stopped=True))
            stored = read_json(self.path)
            self.assertEqual(stored['batches'][first['batch']]['issues'], {missed['id']: 'missing'})
            self.assertNotIn('translationQueue', stored)
            post.side_effect = self.reply
            self.assertEqual(self.cli(*options)[0], 0)
            self.assertEqual([call.args[0]['batch'] for call in post.call_args_list],
                             [first['batch'], second['batch'], third['batch']])
        retry, = prepare(read_json(self.path), 'en')
        self.assertEqual(retry['items'], first['items'][1:])

    def test_cli_only_uses_provider_defaults_on_the_corresponding_official_endpoint(self):
        self.cli('prepare', 'en', str(self.requests), '--page', '1')
        batch, = read_json(self.requests)
        variables = {name: 'value-' + provider for provider, name in KEY_ENV.items()}
        before = read_json(self.path)
        with mock.patch.dict('os.environ', variables), mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            for provider, variable in KEY_ENV.items():
                url = resolve_endpoint(provider, 'demo')
                options = ['send', batch['batch'], '--model', 'demo', '--provider', provider]
                status, body, info = self.cli(*options)
                self.assertEqual(status, 0)
                self.assertIn(variable, info)
                self.assertNotIn(variables[variable], body + info)
                self.assertEqual(self.cli(*options, '--allow-endpoint', url)[0], 0)
                self.assertEqual(post.call_args.kwargs['api_key'], variables[variable])
                atomic_json(self.path, before)
                self.assertEqual(self.cli(*options, '--no-key', '--allow-endpoint', url)[0], 0)
                self.assertEqual(post.call_args.kwargs['api_key'], '')
                atomic_json(self.path, before)

    def test_cli_gateway_preview_and_send_use_resolved_endpoint_without_implicit_official_key(self):
        self.cli('prepare', 'en', str(self.requests), '--page', '1')
        before = read_json(self.path)
        options = ['send-file', str(self.requests), '--model', 'custom/example']
        base = 'http://127.0.0.1:1234/v1'
        url = base + '/chat/completions'
        with (mock.patch.dict('os.environ', {'SUBTITLE_TRANSLATION_KEY': 'not-for-this-server', 'MY_GATEWAY': 'for-gateway'}),
              mock.patch('translation_jobs.send', side_effect=self.reply) as post):
            for destination in (['--base-url', base], ['--endpoint', url]):
                status, body, info = self.cli(*options, *destination)
                self.assertEqual(status, 0)
                self.assertTrue(body.startswith(url))
                self.assertIn('Key source: none', info)
                self.assertNotIn('not-for-this-server', body + info)
                with self.assertRaisesRegex(ValueError, 'Authorize'):
                    self.cli(*options, *destination, '--allow-endpoint', base)
                post.assert_not_called()
                self.assertEqual(self.cli(*options, *destination, '--allow-endpoint', url)[0], 0)
                self.assertEqual(post.call_args.args[1:4], (url, 'custom/example', url))
                self.assertEqual(post.call_args.kwargs['api_key'], '')
                atomic_json(self.path, before)
                post.reset_mock()
            self.assertEqual(self.cli(*options, '--base-url', base, '--key-env', 'MY_GATEWAY', '--allow-endpoint', url)[0], 0)
            self.assertEqual(post.call_args.kwargs['api_key'], 'for-gateway')
            self.assertNotIn('for-gateway', self.path.read_text(encoding='utf-8'))

    def test_single_batch_default_chat_and_partial_reply_only_prepare_missing_items(self):
        self.cli('prepare', 'en', str(self.requests), '--page', '1')
        batch, = read_json(self.requests)
        endpoint = 'http://localhost:5000/v1/chat/completions'
        options = ['send', batch['batch'], '--endpoint', endpoint, '--model', 'local', '--no-key']
        reply, elapsed = self.reply(batch)
        missed = reply['items'].pop()
        with mock.patch.dict('os.environ', {'SUBTITLE_TRANSLATION_KEY': 'not-for-this-server'}), mock.patch(
                'translation_jobs.send', return_value=(reply, elapsed)) as post:
            status, preview, _ = self.cli(*options)
            self.assertEqual(status, 0)
            self.assertIn('messages', preview)
            post.assert_not_called()
            status, output, _ = self.cli(*options, '--allow-endpoint', endpoint)
            self.assertEqual(status, 1)
            self.assertEqual(json.loads(output), dict(accepted=1, issues={missed['id']: 'missing'}))
            self.assertEqual(post.call_args.kwargs, dict(provider='openai', api_key='', usage={}, compact=False, timeout=90))
        project = read_json(self.path)
        self.assertEqual(pending_requests(project, [batch]), [])
        retry, = prepare(project, 'en', number=1)
        self.assertEqual([row['id'] for row in retry['items']], [missed['id']])

    def test_usage_only_counts_saved_model_results_and_distinguishes_missing_totals(self):
        def metered(batch, *args, usage, **kwargs):
            if batch['page'] == 'p1':
                usage.update(inputTokens=125, outputTokens=51, cachedInputTokens=30, reasoningTokens=12)
            if batch['page'] == 'p3':
                usage.update(inputTokens=101, outputTokens=33, cachedInputTokens=0)
            return self.reply(batch)

        self.cli('prepare', 'zh-Hans', str(self.requests), '--reviewed-only')
        url = self.service['endpoint']
        options = ['send-file', str(self.requests), '--provider', 'responses', '--model', 'test-model',
                   '--endpoint', url, '--allow-endpoint', url, '--no-key']
        with mock.patch('translation_jobs.send', side_effect=metered) as post:
            status, result, _ = self.cli(*options)
            self.assertEqual(status, 0)
            totals = dict(savedBatches=3, reportedBatches=2, elapsedMs=36, inputTokens=226,
                          outputTokens=84, cachedInputTokens=30)
            self.assertEqual(json.loads(result)['usage'], totals)
            self.assertNotIn('usage', json.loads(self.cli(*options)[1]))
            self.assertEqual(post.call_count, 3)
        project = read_json(self.path)
        batch = next(iter(project['batches'].values()))
        self.assertEqual(batch['usage']['reasoningTokens'], 12)
        self.assertNotIn('usage', request_fields(batch))
        confirm_manual_translation(project, 1, self.project['pages'][0]['dialogues'][1]['id'], 'en', 'Wind')
        atomic_json(self.path, project)
        before = self.path.read_bytes()
        status, output, _ = self.cli('usage')
        self.assertEqual(status, 0)
        self.assertEqual(json.loads(output), [dict(provider='responses', model='test-model', **totals)])
        self.assertEqual(before, self.path.read_bytes())
        for value in encode(project).values():
            for private in (b'inputTokens', b'reasoningTokens', b'test-model'):
                self.assertNotIn(private, value)

    def test_compact_cli_round_trip_preserves_request_file_and_only_retries_the_stale_revision(self):
        self.cli('prepare', 'zh-Hans', str(self.requests), '--page', '1')
        original, = read_json(self.requests)
        endpoint = self.service['endpoint']
        options = ['send-file', str(self.requests), '--endpoint', endpoint, '--model', 'demo', '--no-key', '--compact']
        with mock.patch('providers.request.build_opener') as opener:
            status, preview, _ = self.cli(*options)
            self.assertEqual(status, 0)
            opener.assert_not_called()
            payload = json.loads(preview.removeprefix(endpoint))
            content = json.loads(payload['messages'][-1]['content'])
            self.assertEqual([row['id'] for row in content['items']], ['L1', 'L2'])
            self.assertEqual(content['batch'].replace('-', ''), original['batch'])
            content['items'] = [dict(content['items'][1], text='风'), dict(content['items'][0], revision=9, text='车站')]
            response = dict(choices=[dict(message=dict(content=json.dumps(content)))],
                            usage=dict(prompt_tokens=107, completion_tokens=54))
            opener.return_value.open.return_value = io.BytesIO(json.dumps(response).encode())
            status, output, _ = self.cli(*options, '--allow-endpoint', endpoint)
            self.assertEqual(status, 1)
            self.assertEqual(json.loads(output)['usage']['inputTokens'], 107)
            self.assertEqual(json.loads(opener.return_value.open.call_args.args[0].data), payload)
        restored = read_json(self.path)
        saved = restored['batches'][original['batch']]
        self.assertTrue(saved['compactIds'])
        self.assertEqual(saved['issues'], {original['items'][0]['id']: 'stale'})
        self.assertEqual(request_fields(saved), original)
        self.assertEqual(pending_requests(restored, read_json(self.requests)), [])
        self.assertEqual(review_sheet(restored, 'zh-Hans')['items'][0]['candidate'], '风')
        retry, = prepare(restored, 'zh-Hans', number=1)
        self.assertEqual(retry['items'], original['items'][:1])

    def test_usage_when_interrupted_does_not_report_unsaved_tokens_as_known(self):
        def interrupted(batch, *args, usage, **kwargs):
            if batch['page'] == 'p2':
                usage.update(inputTokens=99, outputTokens=22)
                raise ValueError('HTTP 503')
            return self.reply(batch)

        batches = plan_translation(self.project, 'en')
        with mock.patch('translation_jobs.send', side_effect=interrupted):
            with self.assertRaisesRegex(ValueError, 'HTTP 503.*not saved: 99 input / 22 output tokens'):
                run_translation(self.project, self.path, batches, **self.service)
        expected = dict(provider='responses', model='demo', reportedBatches=0, savedBatches=1, elapsedMs=12)
        self.assertEqual(json.loads(self.cli('usage')[1]), [expected])

    def test_malformed_replies_and_changed_source_are_rejected_before_edits(self):
        batch, = prepare(self.project, 'zh', number=1)
        for bad in ({'batch': []}, dict(batch, items=[{'id': []}]), dict(batch, items=[{'id': ''}])):
            with self.assertRaises(ValueError):
                receive(self.project, bad)
        self.project['pages'][0]['dialogues'][0]['text'] = 'not the source in the batch'
        report = receive(self.project, self.reply(batch)[0])
        self.assertEqual(report, dict(accepted=1, issues={batch['items'][0]['id']: 'stale'}))

    def test_unidentified_rows_pause_both_modes_and_resume_only_missing_targets(self):
        for compact in (False, True):
            with self.subTest(compact=compact), mock.patch('providers.request.build_opener') as opener:
                project = deepcopy(self.project)
                batches = plan_translation(project, 'en', reviewed_only=False)
                batch = batches[0]
                payload = provider_payload(batch, 'demo', 'responses', compact=compact)
                reply = json.loads(payload['input'])
                first, second = reply['items']
                reply['items'] = [None, dict(first, id=1), dict(first, id='x' * 513), dict(second, text='Wind')]
                content = dict(type='output_text', text=json.dumps(reply))
                response = dict(output=[dict(type='message', content=[content])])
                opener.return_value.open.return_value = io.BytesIO(json.dumps(response).encode())
                result = run_translation(project, self.path, batches, **self.service, compact=compact, remember=True)
                opener.return_value.open.assert_called_once()
                self.assertEqual(result, dict(done=1, total=3, accepted=1, issues=2, stopped=True))
                restored = read_json(self.path)
                self.assertEqual(restored['batches'][batch['batch']]['issues'],
                                 {batch['items'][0]['id']: 'missing', '': 'unknown'})
                saved, = review_sheet(restored, 'en')['items']
                self.assertEqual((saved['id'], saved['candidate']), (batch['items'][1]['id'], 'Wind'))
                remaining = resume_translation(restored)
                self.assertEqual(remaining[0]['items'], batch['items'][:1])
                self.assertEqual(remaining[1:], batches[1:])

    def test_partial_retranslation_retries_only_the_gap_not_the_good_replacements(self):
        old, = prepare(self.project, 'zh', number=1)
        receive(self.project, self.reply(old)[0])
        for row in old['items']:
            approve(self.project, 1, row['id'], old['batch'], 'old')
        redo, = prepare(self.project, 'zh', number=1, redo=True)
        partial, _ = self.reply(redo)
        missed = partial['items'].pop()
        receive(self.project, partial)
        self.assertEqual(translation_gaps(self.project, self.project['pages']),
                         {missed['id']: {'zh': ('zh', 'missing')}})
        retry, = plan_translation(self.project, 'zh', number=1, reviewed_only=False)
        self.assertEqual([row['id'] for row in retry['items']], [missed['id']])
        with mock.patch('translation_jobs.send', side_effect=self.reply):
            run_translation(self.project, self.path, [retry], **self.service)
        self.assertEqual(prepare(self.project, 'zh', number=1), [])
        self.assertEqual(translation_gaps(self.project, self.project['pages']), {})
        for item in self.project['pages'][0]['dialogues']:
            self.assertEqual(current_translation(item, 'zh')['text'], 'old')

    def test_gaps_only_track_requested_lines_and_clear_after_manual_or_late_repair(self):
        first, second = self.project['pages'][0]['dialogues']
        old, = prepare(self.project, 'en', number=1)
        conflicting, = prepare(self.project, 'en', number=1)
        reply, _ = self.reply(conflicting)
        reply['items'] = [reply['items'][0], reply['items'][0], dict(id='other', text='unknown')]
        receive(self.project, reply)
        self.assertEqual(translation_gaps(self.project, self.project['pages']),
                         {first['id']: {'en': ('en', 'duplicate')}, second['id']: {'en': ('en', 'missing')}})
        receive(self.project, self.reply(old)[0])
        self.assertEqual(translation_gaps(self.project, self.project['pages']), {})
        self.assertEqual(prepare(self.project, 'en', number=1), [])
        apply_edit(self.project['pages'][0], dict(op='edit', id=second['id'], text='新しい風'))
        self.assertEqual(translation_gaps(self.project, self.project['pages']),
                         {second['id']: {'en': ('en', 'source-changed')}})
        confirm_manual_translation(self.project, 1, second['id'], 'en', 'New wind')
        self.assertEqual(translation_gaps(self.project, self.project['pages']), {})
        self.assertEqual(prepare(self.project, 'en', number=1), [])

    def test_gap_repair_excludes_unrequested_lines_and_other_languages_even_after_split_and_merge(self):
        page = self.project['pages'][0]
        first, second = page['dialogues']
        batch, = prepare(self.project, 'zh-Hans', number=1)
        reply, _ = self.reply(batch)
        reply['items'].pop()
        receive(self.project, reply)
        self.assertEqual(plan_translation(self.project, 'zh-hans', gaps_only=True), [])
        self.assertEqual(plan_translation(self.project, 'en', gaps_only=True, reviewed_only=False), [])
        self.assertEqual(plan_translation(self.project, 'zh-Hans', number=1, gaps_only=True,
                                          dialogue_ids=[first['id']]), [])
        apply_edit(page, dict(op='edit', id=second['id']))
        missing, = plan_translation(self.project, 'zh-hans', gaps_only=True)
        self.assertEqual([row['id'] for row in missing['items']], [second['id']])
        apply_edit(page, dict(op='edit', id=first['id'], text='駅前'))
        apply_edit(page, dict(op='split', id=second['id'], parts=[dict(text='風', area=[1, 1, 4, 12]),
                                                                 dict(text='鈴', area=[5, 1, 8, 12])]))
        apply_edit(page, dict(op='add', text='untouched', area=[10, 1, 20, 12]))
        revised, = plan_translation(self.project, 'zh-hans', gaps_only=True)
        self.assertEqual([row['text'] for row in revised['items']], ['駅前', '風', '鈴'])
        apply_edit(page, dict(op='merge', ids=[item['id'] for item in page['dialogues'][1:3]]))
        atomic_json(self.path, self.project)
        self.cli('prepare', 'zh-hans', str(self.requests), '--gaps-only', '--reviewed-only')
        repair, = read_json(self.requests)
        self.assertEqual([row['text'] for row in repair['items']], ['駅前', '風鈴'])
        self.assertNotIn('context', repair)
        recovered = read_json(self.path)
        receive(recovered, self.reply(repair)[0])
        self.assertEqual(plan_translation(recovered, 'zh-hans', gaps_only=True), [])
        self.assertTrue(plan_translation(recovered, 'zh-hans'))
        with self.assertRaisesRegex(ValueError, 'either'):
            plan_translation(recovered, 'zh-hans', gaps_only=True, redo=True)

    def test_manual_reconfirmation_can_keep_a_previous_translation_after_a_redo_omission(self):
        item = self.project['pages'][0]['dialogues'][0]
        confirm_manual_translation(self.project, 1, item['id'], 'en', 'Station')
        redo, = prepare(self.project, 'en', number=1, redo=True)
        reply, _ = self.reply(redo)
        reply['items'].pop(0)
        receive(self.project, reply)
        self.assertIn(item['id'], translation_gaps(self.project, self.project['pages']))
        self.assertTrue(confirm_manual_translation(self.project, 1, item['id'], 'en', 'Station'))
        self.assertFalse(confirm_manual_translation(self.project, 1, item['id'], 'en', 'Station'))
        self.assertEqual(translation_gaps(self.project, self.project['pages']), {})
        self.assertEqual(prepare(self.project, 'en', number=1), [])

    def test_unusable_batch_stops_early_and_remains_retryable(self):
        batches = prepare(self.project, 'zh')
        before = deepcopy(self.project)
        reply, elapsed = self.reply(batches[0])
        for row in reply['items']:
            del row['revision']
        with mock.patch('translation_jobs.send', return_value=(reply, elapsed)) as post:
            with self.assertRaisesRegex(ValueError, 'No usable translations'):
                run_translation(self.project, self.path, batches, **self.service)
            post.assert_called_once()
        self.assertEqual(self.project, before)
        self.assertEqual(pending_requests(self.project, batches), batches)

    def test_preflight_rejects_oversize_later_batch_before_sending(self):
        self.project['pages'][1]['dialogues'] = [new_dialogue('字' * 31000, [2, 3, 15, 40], []) for _ in range(24)]
        batches = prepare(self.project, 'zh')
        with mock.patch('translation_jobs.send') as post, self.assertRaisesRegex(ValueError, '2 MiB'):
            run_translation(self.project, self.path, batches, **self.service)
        post.assert_not_called()

    def test_existing_non_ascii_identifier_survives_a_round_trip(self):
        self.project['pages'][0]['dialogues'][0]['id'] = '本页　第二句'
        batches = plan_translation(self.project, 'en', number=1)
        with mock.patch('translation_jobs.send', side_effect=self.reply):
            run_translation(self.project, self.path, batches, **self.service)
        self.assertEqual(review_sheet(self.project, 'en')['items'][0]['id'], '本页　第二句')

    def test_changing_batch_size_preserves_source_order_and_context(self):
        for item in self.project['pages'][0]['dialogues']:
            item['reviewed'] = True
        first, second = plan_translation(self.project, 'en', number=1, context=1, batch_size=1)
        self.assertEqual(first['context']['after'], [{'source': '風1'}])
        self.assertEqual(second['context']['before'], [{'source': '駅1'}])
        with mock.patch('translation_jobs.send', side_effect=self.reply):
            run_translation(self.project, self.path, [first, second], **self.service)
        self.assertEqual([row['source'] for row in review_sheet(self.project, 'en')['items']], ['駅1', '風1'])
        for value in [True, 0, -1, 25]:
            with self.assertRaises(ValueError):
                plan_translation(self.project, 'en', batch_size=value)

    def test_selected_lines_are_page_bound_and_never_expand_to_an_unselected_line(self):
        items = self.project['pages'][0]['dialogues']
        items.append(new_dialogue('花', [3, 4, 14, 27], [], reviewed=True))
        first, second, third = (item['id'] for item in items)
        other_page = self.project['pages'][1]['dialogues'][0]['id']
        for number, selection in ((None, [first]), (1, []), (1, [first, first]), (1, [first, other_page])):
            with self.assertRaises(ValueError):
                plan_translation(self.project, 'zh', number=number, dialogue_ids=selection)
        self.assertEqual(plan_translation(self.project, 'zh', number=1, dialogue_ids=[second]), [])
        atomic_json(self.path, self.project)
        self.cli('prepare', 'en', str(self.requests), '--page', '1', '--dialogue', third, '--dialogue', first)
        request, = read_json(self.requests)
        self.assertEqual([row['id'] for row in request['items']], [first, third])
        self.assertNotIn('context', request)
        self.assertNotIn(second, str(request))
        self.assertNotIn('風1', str(request))
        self.project = read_json(self.path)
        receive(self.project, self.reply(request)[0])
        self.assertEqual(plan_translation(self.project, 'en', number=1, dialogue_ids=[first]), [])
        redo, = plan_translation(self.project, 'en', number=1, dialogue_ids=[first], redo=True)
        self.assertEqual(redo['items'], request['items'][:1])

    def test_glossary_filter_uses_only_requested_lines_not_neighbors_and_persists_the_preview(self):
        terms = {'駅1': 'Station', '風1': 'Wind', '駅2': 'Private place', '無関係': 'Extra term'}
        self.project['pages'][0]['dialogues'][1]['reviewed'] = True
        unfiltered, = plan_translation(self.project, 'en', number=1, glossary=terms)
        self.assertEqual(unfiltered['glossary'], terms)
        limited = plan_translation(self.project, 'en', number=1, glossary=terms, batch_size=1, context=1, matching_terms=True)
        self.assertEqual([batch['glossary'] for batch in limited], [{'駅1': 'Station'}, {'風1': 'Wind'}])
        self.assertIn('駅2', str(limited[-1]['context']))
        self.assertNotIn('Private place', str(limited))
        self.assertNotIn('batches', self.project)
        self.assertEqual(len(terms), 4)
        glossary = self.path.parent / 'terms.json'
        atomic_json(glossary, terms)
        self.cli('prepare', 'en', str(self.requests), '--page', '1', '--glossary', str(glossary),
                 '--batch-size', '1', '--matching-terms')
        requests = read_json(self.requests)
        self.assertEqual([batch['glossary'] for batch in requests], [{'駅1': 'Station'}, {'風1': 'Wind'}])
        self.assertNotIn('Extra term', self.path.read_text(encoding='utf8'))
        loaded = read_json(self.path)
        self.assertEqual([request_fields(batch) for batch in pending_requests(loaded, requests)], requests)
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(self.project, self.path, limited, remember=True, cancelled=lambda: post.call_count == 1,
                            **self.service)
            self.assertEqual(resume_translation(read_json(self.path))[0]['glossary'], {'風1': 'Wind'})

    def test_window_resumes_only_unfinished_redo_after_restart_and_rechecks_context(self):
        for batch in prepare(self.project, 'zh-Hans', reviewed_only=True):
            receive(self.project, self.reply(batch)[0])
        for number, page in enumerate(self.project['pages'], 1):
            item = page['dialogues'][0]
            approve(self.project, number, item['id'], item['translations']['zh-Hans'][0]['batch'], 'old')
        self.assertEqual(plan_translation(self.project, 'zh-hans'), [])
        batches = plan_translation(self.project, 'ZH-hans', redo=True, context=1)
        self.assertEqual({batch['target'] for batch in batches}, {'zh-Hans'})
        before = encode(self.project)
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(self.project, self.path, batches, **self.service, remember=True, compact=True,
                            cancelled=lambda: post.call_count == 1)
            restored = read_json(self.path)
            self.assertEqual(encode(restored), before)
            self.assertEqual(len(restored['translationQueue']), 2)
            self.assertTrue(restored['translationQueueCompact'])
            self.assertNotIn('baseline', request_fields(batches[0]))
            item = restored['pages'][0]['dialogues'][0]
            approve(restored, 1, item['id'], batches[0]['batch'], 'new')
            remaining = resume_translation(restored)
            self.assertEqual([batch['page'] for batch in remaining], ['p2', 'p3'])
            self.assertEqual(remaining[0]['context']['before'][0]['translation'], 'new')
            run_translation(restored, self.path, remaining, **self.service, remember=True)
        self.assertEqual(post.call_count, 3)
        self.assertEqual(resume_translation(read_json(self.path)), [])
        self.assertNotIn('translationQueueCompact', restored)
        self.assertNotIn('translationQueueCompact', read_json(self.path))
        self.assertEqual(len(review_sheet(restored, 'ZH-HANS')['items']), 2)

    def test_first_failure_retains_the_authorized_queue_and_respects_the_selected_timeout(self):
        batches = plan_translation(self.project, 'en', context=2)
        with mock.patch('translation_jobs.send', side_effect=ValueError('HTTP 503')) as post:
            with self.assertRaisesRegex(ValueError, 'HTTP 503'):
                run_translation(self.project, self.path, batches, **self.service, remember=True, compact=True, timeout=300)
            self.assertEqual(post.call_count, 1)
            self.assertEqual(post.call_args.kwargs['timeout'], 300)
        restored = read_json(self.path)
        self.assertEqual(resume_translation(restored), batches)
        self.assertTrue(restored['translationQueueCompact'])
        batches.clear()
        self.assertEqual(self.project, restored)
        for private in ('unit-test-key', self.service['endpoint']):
            self.assertNotIn(private, self.path.read_text(encoding='utf-8'))
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(restored, self.path, resume_translation(restored), **self.service, remember=True)
            self.assertEqual([call.args[0]['page'] for call in post.call_args_list], ['p1', 'p2', 'p3'])
        self.assertNotIn('translationQueue', restored)
        self.assertNotIn('translationQueueCompact', restored)
        self.assertEqual(restored, read_json(self.path))

    def test_queue_preflight_and_checkpoint_failure_leave_previous_work_intact(self):
        self.project['translationQueue'] = plan_translation(self.project, 'en')
        self.project['translationQueueCompact'] = True
        atomic_json(self.path, self.project)
        original = deepcopy(self.project)
        batches = plan_translation(self.project, 'zh')
        with mock.patch('translation_jobs.send') as post:
            with self.assertRaisesRegex(ValueError, 'Timeout'):
                run_translation(self.project, self.path, batches, **self.service, remember=True, timeout=0)
            with mock.patch('translation_jobs.atomic_json', side_effect=OSError('disk full')):
                with self.assertRaisesRegex(OSError, 'disk full'):
                    run_translation(self.project, self.path, batches, **self.service, remember=True)
            post.assert_not_called()
        self.assertEqual(self.project, original)
        self.assertEqual(read_json(self.path), original)

    def test_immediate_stop_and_failed_first_reply_save_preserve_the_full_queue(self):
        batches = plan_translation(self.project, 'en')
        with mock.patch('translation_jobs.send') as post:
            result = run_translation(self.project, self.path, batches, **self.service, remember=True, cancelled=lambda: True)
            self.assertTrue(result['stopped'])
            post.assert_not_called()
        stopped = read_json(self.path)
        self.assertEqual(stopped['translationQueue'], batches)

        def save_queue_only(path, checkpoint):
            if checkpoint.get('batches'):
                raise OSError('disk full')
            atomic_json(path, checkpoint)

        with (mock.patch('translation_jobs.atomic_json', save_queue_only),
              mock.patch('translation_jobs.send', side_effect=self.reply) as post):
            with self.assertRaisesRegex(ValueError, 'page 1: disk full'):
                run_translation(self.project, self.path, resume_translation(self.project), **self.service, remember=True)
            post.assert_called_once()
        self.assertEqual(self.project, stopped)
        self.assertEqual(read_json(self.path), stopped)

    def test_resume_retries_only_unaccepted_rows_after_a_partial_saved_reply(self):
        batches = plan_translation(self.project, 'en', batch_size=2, reviewed_only=False)
        reply, elapsed = self.reply(batches[0])
        reply['items'].pop()
        missed = batches[0]['items'][1]
        with mock.patch('translation_jobs.send', return_value=(reply, elapsed)):
            result = run_translation(self.project, self.path, batches, **self.service, remember=True)
        self.assertEqual(result, dict(done=1, total=3, accepted=1, issues=1, stopped=True))
        restored = read_json(self.path)
        remaining = resume_translation(restored)
        self.assertEqual(len(remaining), 3)
        self.assertEqual(remaining[0]['items'], [missed])
        self.assertEqual(remaining[1]['items'], batches[1]['items'])

    def test_empty_window_reply_keeps_every_target_under_a_new_retry_id(self):
        batches = plan_translation(self.project, 'en', reviewed_only=False)
        reply = dict(batch=batches[0]['batch'], target='en', items=[])
        with mock.patch('translation_jobs.send', return_value=(reply, 5)) as post:
            with self.assertRaisesRegex(ValueError, 'No usable translations .*missing'):
                run_translation(self.project, self.path, batches, **self.service, remember=True, compact=True)
            post.assert_called_once()
        restored = read_json(self.path)
        self.assertEqual(self.project, restored)
        self.assertTrue(restored['translationQueueCompact'])
        self.assertNotIn('batches', restored)
        remaining = resume_translation(restored)
        self.assertNotEqual(remaining[0]['batch'], batches[0]['batch'])
        self.assertEqual(remaining[0]['items'], batches[0]['items'])
        self.assertEqual(remaining[1:], batches[1:])

    def test_received_queue_rebuilds_an_entire_missing_batch_with_a_fresh_identifier(self):
        original, = prepare(self.project, 'en', number=1, context=1)
        original.pop('contextLimit')
        self.project['translationQueue'] = [original]
        receive(self.project, dict(batch=original['batch'], target='en', items=[]))
        atomic_json(self.path, self.project)
        restored = read_json(self.path)
        retry, = resume_translation(restored)
        self.assertNotEqual(retry['batch'], original['batch'])
        self.assertEqual(retry['items'], original['items'])
        self.assertNotIn('issues', retry)
        self.assertEqual(restored, self.project)
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(restored, self.path, [retry], **self.service, remember=True)
            post.assert_called_once()
        self.assertEqual(read_json(self.path)['batches'][original['batch']], original)
        self.assertEqual(resume_translation(restored), [])
        self.assertEqual(translation_gaps(restored, restored['pages']), {})

    def test_received_queue_rechecks_repairs_notes_revisions_and_merged_dialogues(self):
        first, second, third = self.project['pages']
        original, revised = first['dialogues']
        annotated, repaired = second['dialogues']
        apply_edit(second, dict(op='note', id=annotated['id'], revision=1, text='original detail'))
        third['dialogues'].append(new_dialogue('山', [3, 4, 14, 27], [], reviewed=True))
        batches = prepare(self.project, 'en', include_notes=True)
        self.project['translationQueue'] = deepcopy(batches)
        for index, batch in enumerate(batches):
            reply, _ = self.reply(batch)
            reply['items'] = reply['items'][:1] if index == 0 else []
            receive(self.project, reply)
        apply_edit(first, dict(op='edit', id=revised['id'], text='new source'))
        apply_edit(second, dict(op='note', id=annotated['id'], revision=1, text='private replacement'))
        confirm_manual_translation(self.project, 2, repaired['id'], 'en', 'fixed')
        merged = [item['id'] for item in third['dialogues'][:2]]
        apply_edit(third, dict(op='merge', ids=merged))
        skipped = []
        remaining, = resume_translation(self.project, skipped=skipped)
        self.assertEqual(remaining['items'], batches[2]['items'][2:])
        self.assertEqual([(row['id'], row['reason']) for row in skipped],
                         [(original['id'], 'received'), (revised['id'], 'source-changed'),
                          (annotated['id'], 'note-changed'), (repaired['id'], 'translation-changed'),
                          (merged[0], 'restructured'), (merged[1], 'restructured')])

    def test_received_queue_reorders_batches_and_refreshes_context_after_split(self):
        page = self.project['pages'][0]
        first, second = page['dialogues']
        second['reviewed'] = True
        middle = new_dialogue('山道', [3, 4, 14, 27], [], reviewed=True)
        page['dialogues'].insert(1, middle)
        batches = prepare(self.project, 'en', number=1, context=1, batch_size=1)
        self.project['translationQueue'] = deepcopy(batches)
        for batch in batches:
            receive(self.project, dict(batch=batch['batch'], target='en', items=[]))
        apply_edit(page, dict(op='order', ids=[second['id'], middle['id'], first['id']]))
        parts = [dict(text='山', area=[3, 4, 14, 15]), dict(text='道', area=[3, 15, 14, 27])]
        apply_edit(page, dict(op='split', id=middle['id'], parts=parts))
        skipped = []
        left, right = resume_translation(self.project, skipped=skipped)
        self.assertEqual(skipped, [dict(page=1, id=middle['id'], reason='restructured')])
        self.assertEqual(left['items'], batches[2]['items'])
        self.assertEqual(right['items'], batches[0]['items'])
        self.assertEqual(left['context']['after'], [dict(source='山')])
        self.assertEqual(right['context']['before'], [dict(source='道')])

    def test_resume_prunes_processed_redo_rows_and_splits_context_without_expanding_the_scope(self):
        page = self.project['pages'][1]
        page['dialogues'][1]['reviewed'] = True
        page['dialogues'].append(new_dialogue('山', [3, 4, 14, 27], [], reviewed=True))
        first, middle, last = page['dialogues']
        for item in page['dialogues']:
            confirm_manual_translation(self.project, 2, item['id'], 'en', 'old')
        apply_edit(page, dict(op='note', id=middle['id'], revision=1, text='removed note'))
        batches = plan_translation(self.project, 'en', redo=True, context=2, matching_terms=True, include_notes=True,
                                   glossary={'駅2': 'Station', '風2': 'Wind', '山': 'Mountain'})
        self.assertEqual(len(batches), 3)
        self.assertNotIn('matchingTerms', request_fields(batches[1]))
        self.assertNotIn('contextLimit', request_fields(batches[1]))
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(self.project, self.path, batches, **self.service, remember=True, compact=True,
                            cancelled=lambda: post.call_count == 1)
        restored = read_json(self.path)
        confirm_manual_translation(restored, 2, middle['id'], 'en', 'manually repaired')
        restored['pages'][0]['dialogues'][1]['reviewed'] = True
        before = deepcopy(restored)
        skipped = []
        remaining = resume_translation(restored, skipped=skipped)
        self.assertEqual(restored, before)
        self.assertEqual(skipped, [dict(page=2, id=middle['id'], reason='translation-changed')])
        left, right, final = remaining
        self.assertEqual(final['items'], batches[-1]['items'])
        self.assertEqual(final['context']['before'][0], dict(source='風2', translation='manually repaired'))
        self.assertEqual(len({left['batch'], right['batch'], batches[1]['batch']}), 3)
        self.assertEqual(left['items'], batches[1]['items'][:1])
        self.assertEqual(right['items'], batches[1]['items'][2:])
        self.assertEqual(list(left['baseline']), [first['id']])
        self.assertEqual(list(right['baseline']), [last['id']])
        self.assertEqual(left['glossary'], {'駅2': 'Station'})
        self.assertEqual(right['glossary'], {'山': 'Mountain'})
        self.assertNotIn('removed note', str(remaining))
        self.assertEqual(left['context']['before'], [{'source': '駅1'}, {'source': '風1'}])
        self.assertEqual(left['context']['after'][0], dict(source='風2', translation='manually repaired'))
        self.assertEqual(right['context']['before'][-1], left['context']['after'][0])
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(restored, self.path, remaining, **self.service, remember=True,
                            cancelled=lambda: post.call_count == 1)
        self.assertEqual(read_json(self.path)['translationQueue'], remaining[1:])
        self.assertNotIn('translationQueueCompact', restored)
        self.assertEqual(resume_translation(restored), remaining[1:])
        self.assertEqual(current_translation(restored['pages'][1]['dialogues'][1], 'en')['text'], 'manually repaired')

    def test_resume_skips_revised_source_and_notes_without_sending_new_notes(self):
        page = self.project['pages'][0]
        first, second = page['dialogues']
        apply_edit(page, dict(op='note', id=first['id'], revision=1, text='previewed'))
        batches = plan_translation(self.project, 'en', include_notes=True, reviewed_only=False, glossary={'山': 'Hill'})
        self.assertEqual(batches[0]['items'][0]['note'], 'previewed')
        self.project['translationQueue'] = batches
        apply_edit(page, dict(op='note', id=first['id'], revision=1, text='new private detail'))
        second['reviewed'] = True
        apply_edit(page, dict(op='note', id=second['id'], revision=1, text='extra private detail'))
        with mock.patch('translation_jobs.send') as post, self.assertRaisesRegex(ValueError, 'note changed'):
            run_translation(self.project, self.path, batches, **self.service, remember=True)
        post.assert_not_called()
        other = self.project['pages'][1]
        revised = other['dialogues'][0]
        apply_edit(other, dict(op='edit', id=revised['id'], text='revised'))
        skipped = []
        remaining = resume_translation(self.project, skipped=skipped)
        self.assertEqual(skipped, [dict(page=1, id=first['id'], reason='note-changed'),
                                   dict(page=2, id=revised['id'], reason='source-changed')])
        self.assertEqual(remaining[0]['items'], batches[0]['items'][1:])
        self.assertEqual(remaining[0]['glossary'], {'山': 'Hill'})
        self.assertEqual(remaining[1]['items'], batches[1]['items'][1:])
        self.assertEqual(remaining[2], batches[2])
        self.assertNotIn('private detail', str(remaining))
        self.assertNotIn('previewed', str(remaining))
        self.assertNotIn('note', remaining[0]['items'][0])

    def test_resume_can_omit_saved_notes_after_rechecking_them_without_adding_new_notes(self):
        first_page, second_page, third_page = self.project['pages']
        for page in (first_page, second_page):
            item = page['dialogues'][0]
            apply_edit(page, dict(op='note', id=item['id'], revision=1, text='shared detail'))
        original = prepare(self.project, 'en', reviewed_only=True, include_notes=True)
        self.project['translationQueue'] = deepcopy(original)
        changed = second_page['dialogues'][0]
        apply_edit(second_page, dict(op='note', id=changed['id'], revision=1, text='changed detail'))
        extra = third_page['dialogues'][0]
        apply_edit(third_page, dict(op='note', id=extra['id'], revision=1, text='unselected detail'))
        before = deepcopy(self.project)
        self.assertEqual(resume_translation(self.project), [original[0], original[2]])
        self.assertEqual(resume_translation(self.project, include_notes=True), [original[0], original[2]])
        skipped = []
        without_notes = resume_translation(self.project, include_notes=False, skipped=skipped)
        self.assertEqual(skipped, [dict(page=2, id=changed['id'], reason='note-changed')])
        self.assertNotEqual(without_notes[0]['batch'], original[0]['batch'])
        self.assertEqual(without_notes[1], original[2])
        self.assertEqual(self.project, before)
        with mock.patch('translation_jobs.send', side_effect=self.reply) as post:
            run_translation(self.project, self.path, without_notes, **self.service, remember=True)
            self.assertEqual(post.call_count, 2)
            for call in post.call_args_list:
                self.assertNotIn('note', call.args[0]['items'][0])

    def test_legacy_queue_rechecks_reading_order_and_keeps_new_dialogues_out_of_targets(self):
        page = self.project['pages'][0]
        first, second = page['dialogues']
        batch, = plan_translation(self.project, 'en', number=1, context=1, reviewed_only=False)
        batch.pop('contextLimit')
        self.project['translationQueue'] = [batch]
        apply_edit(page, dict(op='add', text='bridge', area=[3, 4, 14, 27]))
        inserted = page['dialogues'][-1]
        apply_edit(page, dict(op='order', ids=[second['id'], inserted['id'], first['id']]))
        left, right = resume_translation(self.project)
        self.assertEqual(left['items'], batch['items'][1:])
        self.assertEqual(right['items'], batch['items'][:1])
        self.assertEqual(left['context']['after'], [{'source': 'bridge'}])
        self.assertEqual(right['context']['before'], [{'source': 'bridge'}])

    def test_old_queue_skips_received_or_removed_lines_and_can_be_explicitly_cleared(self):
        batches = prepare(self.project, 'en', context=1, reviewed_only=True)
        for batch in batches:
            batch.pop('contextLimit')
        self.project['translationQueue'] = deepcopy(batches)
        self.project['translationQueueCompact'] = True
        receive(self.project, self.reply(batches[0])[0])
        self.project['pages'][1]['sourceLanguage'] = 'fr'
        self.project['pages'].pop()
        atomic_json(self.path, self.project)
        original = deepcopy(self.project)
        skipped = []
        self.assertEqual(resume_translation(self.project, skipped=skipped), [])
        self.assertEqual([(row['page'], row['reason']) for row in skipped],
                         [(1, 'received'), (2, 'source-changed'), (None, 'source-changed')])
        with mock.patch('translation_jobs.atomic_json', side_effect=OSError('disk full')):
            with self.assertRaisesRegex(OSError, 'disk full'):
                clear_translation_queue(self.project, self.path)
        self.assertEqual(self.project, original)
        self.assertEqual(read_json(self.path), original)
        clear_translation_queue(self.project, self.path)
        original.pop('translationQueue')
        original.pop('translationQueueCompact')
        self.assertEqual(self.project, original)
        self.assertEqual(read_json(self.path), original)

    def test_pending_file_cannot_resend_dialogues_handled_by_another_job(self):
        self.cli('prepare', 'zh-hans', str(self.requests))
        project = read_json(self.path)
        newer, = prepare(project, 'zh-Hans', number=1)
        receive(project, self.reply(newer)[0])
        approve(project, 1, newer['items'][0]['id'], newer['batch'])
        atomic_json(self.path, project)
        with mock.patch('translation_jobs.send') as post, self.assertRaisesRegex(ValueError, 'Translation changed'):
            self.cli('send-file', str(self.requests), '--model', 'demo', '--endpoint', self.service['endpoint'],
                     '--allow-endpoint', self.service['endpoint'], '--no-key')
        post.assert_not_called()
        redo, = prepare(project, 'zh-Hans', number=1, redo=True)
        approve(project, 1, newer['items'][1]['id'], newer['batch'])
        with mock.patch('translation_jobs.send') as post, self.assertRaisesRegex(ValueError, 'Translation changed'):
            run_translation(project, self.path, [redo], **self.service)
        post.assert_not_called()

    def test_prepared_target_spelling_survives_a_manual_revision_on_a_different_page(self):
        requests = prepare(self.project, 'zh-hans', number=1, reviewed_only=True)
        key = self.project['pages'][1]['dialogues'][0]['id']
        confirm_manual_translation(self.project, 2, key, 'zh-Hans', '人工稿')
        with mock.patch('translation_jobs.send', side_effect=self.reply):
            run_translation(self.project, self.path, requests, **self.service)
        self.assertEqual(pending_requests(self.project, requests), [])
        sheet = review_sheet(self.project, 'zh-hans')
        self.assertEqual(sheet['target'], 'zh-Hans')
        row, = sheet['items']
        approve(self.project, 1, row['id'], row['batch'])
        self.assertEqual(set(self.project['pages'][0]['dialogues'][0]['translations']), {'zh-Hans'})
        self.assertEqual([batch['page'] for batch in plan_translation(self.project, 'zh-HANS')], ['p3'])
