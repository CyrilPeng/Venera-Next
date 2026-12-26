import http.server
import json
import threading
import unittest
from unittest import mock

from providers import (ENDPOINTS, KEY_ENV, MAX_BYTES, PROVIDERS, provider_payload, provider_reply,
                       provider_usage, resolve_endpoint, send)


class ProviderTest(unittest.TestCase):
    def setUp(self):
        self.batch = dict(batch='b1', page='local-page', source='ja', target='zh-Hans', glossary={'駅': '车站'},
                          items=[dict(id='line', revision=2, text='駅で会おう', area=[1, 2, 3, 4], private='hidden')],
                          context=dict(before=[dict(source='明日', translation='明天', id='private-id')], after=[]))
        self.reply = dict(batch='b1', target='zh-Hans', items=[dict(id='line', revision=2, text='车站见')])
        self.content = json.dumps(self.reply, ensure_ascii=False)
        self.calls = []

    def serve(self):
        owner = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                owner.calls.append((self.path, self.headers, body))
                self.send_response(owner.status, 'private diagnostic')
                if owner.status == 307:
                    self.send_header('Location', owner.host + '/redirect')
                self.end_headers()
                self.wfile.write(json.dumps(owner.response).encode())

            def log_message(self, *args):
                pass

        server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
        self.host = f'http://127.0.0.1:{server.server_port}'
        self.status = 200
        worker = threading.Thread(target=server.serve_forever, args=(.02,), daemon=True)
        worker.start()
        self.addCleanup(server.server_close)
        self.addCleanup(worker.join, 2)
        self.addCleanup(server.shutdown)

    def test_timeout_is_bounded_and_never_retries_a_slow_model(self):
        host = 'http://127.0.0.1:1/test'
        with mock.patch('providers.request.build_opener') as factory:
            for invalid in [False, 9, 901, 45.5]:
                with self.assertRaisesRegex(ValueError, 'Timeout'):
                    send(self.batch, host, 'model', host, api_key='', timeout=invalid)
            factory.assert_not_called()
            opened = factory.return_value.open
            opened.side_effect = TimeoutError('private')
            with self.assertRaisesRegex(ValueError, 'timed out after 300s') as raised:
                send(self.batch, host, 'model', host, api_key='', timeout=300)
            self.assertNotIn('private', str(raised.exception))
            opened.assert_called_once()
            self.assertEqual(opened.call_args.kwargs['timeout'], 300)

    def test_only_selected_scene_notes_are_in_the_four_protocols_and_do_not_replace_instructions(self):
        self.batch['items'][0]['note'] = 'The station master is addressing a child.'
        self.batch['context']['before'][0]['note'] = 'private neighbor'
        for provider in PROVIDERS:
            for compact in (True, False):
                with self.subTest(provider=provider, compact=compact):
                    preview = provider_payload(self.batch, 'local', provider, compact=compact)
                    if provider == 'gemini':
                        content = preview['contents'][0]['parts'][0]['text']
                    elif provider == 'responses':
                        content = preview['input']
                    else:
                        content = preview['messages'][-1]['content']
                    row, = json.loads(content)['items']
                    self.assertEqual(row['note'], self.batch['items'][0]['note'])
                    self.assertEqual(row['id'], 'L1' if compact else 'line')
                    self.assertEqual(str(preview).count(row['note']), 1)
                    self.assertNotIn('private', str(preview))
        self.batch['items'][0]['note'] = '文' * 257
        with self.assertRaisesRegex(ValueError, '256'):
            provider_payload(self.batch, 'test')

    def test_four_protocols_use_the_preview_body_and_only_their_auth_header(self):
        self.serve()
        start, end = self.content[:-5], self.content[-5:]
        responses = {
            'openai': dict(choices=[dict(finish_reason='stop', message=dict(role='assistant', content=self.content))]),
            'responses': dict(status='completed', output=[dict(type='reasoning', summary=[]),
                              dict(type='message', role='assistant', status='completed', content=[
                                  dict(type='output_text', text=start), dict(type='output_text', text=end)])]),
            'anthropic': dict(type='message', role='assistant', stop_reason='end_turn', content=[
                dict(type='thinking', thinking='not part of the JSON'), dict(type='redacted_thinking', data='hidden'),
                dict(type='text', text=start), dict(type='text', text=end)]),
            'gemini': dict(candidates=[dict(finishReason='STOP', content=dict(role='model', parts=[
                dict(thought=True, text='ignore'), dict(text=start), dict(text=end)]))]),
        }
        reports = {
            'openai': dict(prompt_tokens=100, completion_tokens=25, total_tokens=125,
                           prompt_tokens_details=dict(cached_tokens=60, cache_write_tokens=10),
                           completion_tokens_details=dict(reasoning_tokens=5)),
            'responses': dict(input_tokens=100, output_tokens=25, total_tokens=125,
                              input_tokens_details=dict(cached_tokens=60, cache_write_tokens=10),
                              output_tokens_details=dict(reasoning_tokens=5)),
            'anthropic': dict(input_tokens=30, output_tokens=25, cache_read_input_tokens=60,
                              cache_creation_input_tokens=10, output_tokens_details=dict(thinking_tokens=5)),
            'gemini': dict(promptTokenCount=100, candidatesTokenCount=20, cachedContentTokenCount=60,
                           thoughtsTokenCount=5, totalTokenCount=125),
        }
        routes = {'openai': '/v1/chat/completions', 'responses': '/v1/responses', 'anthropic': '/v1/messages',
                  'gemini': '/v1beta/models/{model}:generateContent'}
        for provider, route in routes.items():
            with self.subTest(provider=provider):
                self.response = responses[provider]
                report_key = 'usageMetadata' if provider == 'gemini' else 'usage'
                self.response[report_key] = dict(reports[provider], private='test-only', extra_count=1234)
                endpoint = self.host + route
                url = resolve_endpoint(provider, 'custom-model', endpoint)
                preview = provider_payload(self.batch, 'custom-model', provider)
                usage = {}
                reply, elapsed = send(self.batch, endpoint, 'custom-model', url, provider=provider,
                                      api_key='test-only', usage=usage)
                self.assertGreaterEqual(elapsed, 0)
                self.assertEqual(reply, self.reply)
                expected = dict(inputTokens=100, outputTokens=25, cachedInputTokens=60, reasoningTokens=5)
                if provider != 'gemini':
                    expected['cacheWriteTokens'] = 10
                self.assertEqual(usage, expected)
                path, headers, payload = self.calls[-1]
                self.assertEqual(path, route.format(model='custom-model'))
                self.assertEqual(payload, preview)
                self.assertEqual(headers.get('Authorization'), 'Bearer test-only' if provider in ('openai', 'responses') else None)
                self.assertEqual(headers.get('x-api-key'), 'test-only' if provider == 'anthropic' else None)
                self.assertEqual(headers.get('anthropic-version'), '2023-06-01' if provider == 'anthropic' else None)
                self.assertEqual(headers.get('x-goog-api-key'), 'test-only' if provider == 'gemini' else None)
                self.assertEqual(headers.get('Content-Type'), 'application/json')
                if provider != 'gemini':
                    self.assertEqual(payload['model'], 'custom-model')
                if provider == 'openai':
                    system, user = payload['messages']
                    self.assertEqual(system['role'], 'system')
                    self.assertEqual(user['role'], 'user')
                    content = user['content']
                elif provider == 'responses':
                    self.assertFalse(payload['store'])
                    self.assertIn('JSON', payload['instructions'])
                    content = payload['input']
                elif provider == 'anthropic':
                    self.assertIn('JSON', payload['system'])
                    self.assertGreater(payload['max_tokens'], 0)
                    user, = payload['messages']
                    self.assertEqual(user['role'], 'user')
                    content = user['content']
                else:
                    self.assertNotIn('model', payload)
                    self.assertIn('JSON', payload['systemInstruction']['parts'][0]['text'])
                    self.assertEqual(payload['generationConfig']['responseMimeType'], 'application/json')
                    user, = payload['contents']
                    self.assertEqual(user['role'], 'user')
                    content = user['parts'][0]['text']
                self.assertEqual(json.loads(content), dict(batch='b1', source='ja', target='zh-Hans', glossary={'駅': '车站'},
                                 items=[dict(id='line', revision=2, text='駅で会おう')],
                                 context=dict(before=[dict(source='明日', translation='明天')], after=[])))
                self.assertNotIn('test-only', json.dumps(payload))
        self.assertEqual(len(self.calls), 4)

    def test_missing_or_invalid_counts_do_not_override_the_reply_or_trust_generated_usage(self):
        content = json.dumps(dict(self.reply, usage=dict(prompt_tokens=100, completion_tokens=25)))
        envelope = dict(choices=[dict(message=dict(content=content))])
        reports = [None, [], {}, dict(total_tokens=125), dict(prompt_tokens=100), dict(completion_tokens=25)]
        for invalid in (None, True, -1, 2**53, 2.5, '10', [], {}):
            reports.append(dict(prompt_tokens=invalid, completion_tokens=25))
            reports.append(dict(prompt_tokens=100, completion_tokens=invalid))
        for report in reports:
            with self.subTest(report=report):
                usage = {}
                packet = json.dumps(dict(envelope, usage=report))
                reply = provider_reply(packet, 'openai', self.batch, usage=usage)
                self.assertEqual(reply['items'], self.reply['items'])
                self.assertEqual(usage, {})

    def test_compact_transport_maps_only_exact_aliases_and_retains_the_full_batch_on_all_protocols(self):
        self.serve()
        batch = dict(self.batch, batch='1234567890abcdef1234567890abcdef', items=[
            dict(id='L1', revision=1, text='今'), dict(id='private-dialogue-id', revision=3, text='駅')])
        reference = '12345678-90ab-cdef-1234-567890abcdef'
        content = json.dumps(dict(batch=reference, target='zh-Hans', items=[
            dict(id='LL2', revision=3, text='车站'), dict(id='LL1', revision=1, text='现在')]))
        replies = {
            'openai': dict(choices=[dict(message=dict(content=content))]),
            'responses': dict(output=[dict(type='message', content=[dict(type='output_text', text=content)])]),
            'anthropic': dict(stop_reason='end_turn', content=[dict(type='text', text=content)]),
            'gemini': dict(candidates=[dict(finishReason='STOP', content=dict(parts=[dict(text=content)]))]),
        }
        for provider, response in replies.items():
            with self.subTest(provider=provider):
                self.response = response
                url = self.host + ('/demo:generateContent' if provider == 'gemini' else '/test')
                preview = provider_payload(batch, 'demo', provider, compact=True)
                reply, _ = send(batch, url, 'demo', url, provider=provider, api_key='', compact=True)
                self.assertEqual(self.calls[-1][2], preview)
                self.assertNotIn('private-dialogue-id', json.dumps(preview))
                if provider == 'gemini':
                    sent = preview['contents'][0]['parts'][0]['text']
                elif provider == 'responses':
                    sent = preview['input']
                else:
                    sent = preview['messages'][-1]['content']
                self.assertEqual(json.loads(sent)['batch'], reference)
                self.assertIn('"id":"LL2","revision":3', sent)
                self.assertEqual(reply['batch'], batch['batch'])
                self.assertEqual(reply['items'], [dict(id='private-dialogue-id', revision=3, text='车站'),
                                                  dict(id='L1', revision=1, text='现在')])
        self.assertEqual(batch['items'][1]['id'], 'private-dialogue-id')

    def test_compact_reply_never_accepts_a_project_id_or_guesses_from_position(self):
        def parse(items, batch='b1'):
            content = json.dumps(dict(self.reply, batch=batch, items=items))
            packet = json.dumps(dict(choices=[dict(message=dict(content=content))]))
            return provider_reply(packet, 'openai', self.batch, compact=True)

        with self.assertRaisesRegex(ValueError, 'project ID'):
            parse(self.reply['items'])
        with self.assertRaisesRegex(ValueError, 'project ID'):
            parse([None, dict(id='L1', text='站', revision=2), *self.reply['items']])
        with self.assertRaisesRegex(ValueError, 'different batch'):
            parse([dict(id='L1', text='站', revision=2)], 'b11')
        for invalid in (None, [dict(id=1)], [dict(id=['L1'])], [None, dict(id='x' * 513)]):
            with self.assertRaises(ValueError):
                parse(invalid)
        rows = parse([dict(id=key, text='站', revision=2) for key in ('L9', 'L1', 'L1')])['items']
        self.assertEqual([row['id'] for row in rows], ['L9', 'line', 'line'])

    def test_rejected_batch_can_still_report_usage_without_accepting_its_content(self):
        envelope = dict(usage=dict(prompt_tokens=32, completion_tokens=14),
                        choices=[dict(message=dict(content=json.dumps(dict(self.reply, batch='wrong'))))])
        usage = {}
        with self.assertRaisesRegex(ValueError, 'different batch'):
            provider_reply(json.dumps(envelope), 'openai', self.batch, usage=usage)
        self.assertEqual(usage, dict(inputTokens=32, outputTokens=14))

    def test_reports_only_valid_subtotals_and_preserves_explicit_zeroes(self):
        report = dict(prompt_tokens=10, completion_tokens=4, prompt_tokens_details=dict(cached_tokens=0),
                      completion_tokens_details=dict(reasoning_tokens=0))
        self.assertEqual(provider_usage(dict(usage=report), 'openai'),
                         dict(inputTokens=10, outputTokens=4, cachedInputTokens=0, reasoningTokens=0))
        for prompt, completion in [(None, []), (dict(cached_tokens=True), dict(reasoning_tokens='private')),
                                   (dict(cached_tokens=7, cache_write_tokens=4), dict(reasoning_tokens=5))]:
            with self.subTest(prompt=prompt, completion=completion):
                report.update(prompt_tokens_details=prompt, completion_tokens_details=completion)
                self.assertEqual(provider_usage(dict(usage=report), 'openai'), dict(inputTokens=10, outputTokens=4))
        report = dict(input_tokens=0, output_tokens=0, cache_read_input_tokens=3)
        self.assertEqual(provider_usage(dict(usage=report), 'anthropic'),
                         dict(inputTokens=3, outputTokens=0, cachedInputTokens=3))
        self.assertEqual(provider_usage(dict(usage=report), 'responses'), dict(inputTokens=0, outputTokens=0))
        self.assertEqual(provider_usage(dict(usage=report), 'gemini'), {})
        report = dict(promptTokenCount=10, candidatesTokenCount=4, toolUsePromptTokenCount=7, cachedContentTokenCount=11)
        self.assertEqual(provider_usage(dict(usageMetadata=report), 'gemini'), dict(inputTokens=17, outputTokens=4))

    def test_only_the_concrete_endpoint_can_be_authorized(self):
        self.assertEqual(set(PROVIDERS), set(ENDPOINTS))
        self.assertEqual(resolve_endpoint('gemini', 'demo'),
                         'https://generativelanguage.googleapis.com/v1beta/models/demo:generateContent')
        self.assertEqual(resolve_endpoint('responses', 'demo'), 'https://api.openai.com/v1/responses')
        self.assertEqual(resolve_endpoint('anthropic', 'demo'), 'https://api.anthropic.com/v1/messages')
        self.assertEqual(resolve_endpoint('openai', 'custom/model'), 'https://api.openai.com/v1/chat/completions')
        self.assertEqual(resolve_endpoint('openai', 'custom/model', 'http://[::1]:1234/v1'), 'http://[::1]:1234/v1')
        with mock.patch('providers.request.build_opener') as opener:
            for url in ('http://example.org/v1', 'https://name@host/v1', 'https://host/path?token=secret',
                        'https://host/v1#fragment', 'https://host:bad/v1', 'https://host\n/v1', 'https://host\\bad/path'):
                with self.subTest(url=url), self.assertRaises(ValueError):
                    send(self.batch, url, 'demo', url, api_key='')
            for model, endpoint, allowed in [('demo', None, None), ('demo', ENDPOINTS['gemini'], ENDPOINTS['gemini']),
                                             ('other', resolve_endpoint('gemini', 'demo'), resolve_endpoint('gemini', 'demo')),
                                             ('bad/name', None, 'https://host'), ('demo', 'https://{model}/v1', 'https://demo/v1')]:
                with self.assertRaises(ValueError):
                    send(self.batch, endpoint, model, allowed, provider='gemini', api_key='')
            opener.assert_not_called()

    def test_gateway_base_urls_expand_only_explicit_resources_and_authorize_the_result(self):
        self.serve()
        self.response = dict(error={'message': 'no content'})
        custom = self.host + '/proxy/v1/'
        routes = {'openai': 'chat/completions', 'responses': 'responses', 'anthropic': 'messages',
                  'gemini': 'models/demo:generateContent'}
        for provider, route in routes.items():
            model = 'demo' if provider == 'gemini' else 'custom/example'
            url = resolve_endpoint(provider, model, base_url=custom)
            self.assertEqual(url, custom + route)
            self.assertEqual(resolve_endpoint(provider, model, base_url=custom[:-1]), url)
            with self.assertRaisesRegex(ValueError, 'authorize'):
                send(self.batch, url, model, custom, provider=provider)
            with self.assertRaisesRegex(ValueError, 'reported an error'):
                send(self.batch, url, model, url, provider=provider)
            self.assertEqual(self.calls[-1][0], '/proxy/v1/' + route)
            with self.assertRaises(ValueError):
                resolve_endpoint(provider, model, base_url=url)
        self.assertEqual(len(self.calls), 4)
        for invalid in ('', 'http://remote/v1', 'https://user@host/v1', 'https://host/v1?key=1',
                        'https://host/v1#key', 'https://host/{model}', 'not an address'):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                resolve_endpoint('openai', 'demo', base_url=invalid)
        with self.assertRaises(ValueError):
            resolve_endpoint('openai', 'demo', custom, base_url=custom)

    def test_transport_does_not_pick_up_ambient_credentials_when_gateway_has_no_key(self):
        self.serve()
        self.response = dict(error={'message': 'no content'})
        with mock.patch.dict('os.environ', {name: 'key-' + provider for provider, name in KEY_ENV.items()}):
            for provider in PROVIDERS:
                url = self.host + ('/demo:generateContent' if provider == 'gemini' else '/')
                with self.subTest(provider=provider), self.assertRaisesRegex(ValueError, 'reported an error'):
                    send(self.batch, url, 'demo', url, provider=provider)
                for header in ('Authorization', 'x-api-key', 'x-goog-api-key'):
                    self.assertIsNone(self.calls[-1][1].get(header))

    def test_rejects_incomplete_refused_or_ambiguous_replies(self):
        text = dict(type='text', text=self.content)
        message = dict(type='message', content=[dict(type='output_text', text=self.content)])
        candidate = dict(finishReason='STOP', content=dict(parts=[dict(text=self.content)]))
        examples = {
            'openai': [dict(choices=[dict(finish_reason='length', message=dict(content=self.content))]),
                       dict(choices=[dict(message=dict(content=self.content, refusal='no'))]),
                       dict(choices=[dict(message=dict(content=self.content, tool_calls=[{}]))]),
                       dict(choices=[]), dict(error={'message': 'private diagnostic'})],
            'responses': [dict(status='incomplete', output=[message]), dict(output=[dict(message, status='in_progress')]),
                          dict(output=[message, dict(type='function_call')]),
                          dict(output=[dict(message, content=[dict(type='refusal', refusal='no')])]),
                          dict(output=[dict(type='reasoning')])],
            'anthropic': [dict(stop_reason='max_tokens', content=[text]), dict(stop_reason='refusal', content=[text]),
                          dict(stop_reason='end_turn', content=[text, dict(type='tool_use')])],
            'gemini': [dict(candidates=[dict(candidate, finishReason='MAX_TOKENS')]),
                       dict(promptFeedback=dict(blockReason='SAFETY'), candidates=[candidate]),
                       dict(candidates=[candidate, candidate]),
                       dict(candidates=[dict(candidate, content=dict(parts=[dict(functionCall={'name': 'not-text'})]))])],
        }
        for provider, replies in examples.items():
            for response in replies:
                with self.subTest(provider=provider, response=response), self.assertRaises(ValueError):
                    provider_reply(json.dumps(response), provider, self.batch)

    def test_json_boundaries_and_reply_identity(self):
        def decode(content):
            packet = dict(choices=[dict(message=dict(content=content))])
            return provider_reply(json.dumps(packet), 'openai', self.batch)

        self.assertEqual(decode('```json\n' + self.content + '\n```'), self.reply)
        self.assertEqual(decode([dict(type='text', text=self.content)]), self.reply)
        for content in ('prefix' + self.content, self.content * 2, '{"batch":"bad",' + self.content[1:],
                        json.dumps(dict(self.reply, batch='other')), json.dumps(dict(self.reply, target='de')), '', '[]'):
            with self.subTest(content=content), self.assertRaises(ValueError):
                decode(content)

    def test_no_redirect_no_credential_leak_and_bounded_response(self):
        self.serve()
        self.response = dict(message='private diagnostic')
        for status in (307, 429):
            self.status = status
            with self.assertRaisesRegex(ValueError, f'HTTP {status}$'):
                send(self.batch, self.host, 'demo', self.host, api_key='private-key')
        self.assertEqual(len(self.calls), 2)
        self.status = 200
        self.response = dict(data='x' * MAX_BYTES)
        with mock.patch.dict('os.environ', {'SUBTITLE_TRANSLATION_KEY': 'unused'}), self.assertRaisesRegex(ValueError, '2 MiB'):
            send(self.batch, self.host, 'demo', self.host, api_key='')
        self.assertIsNone(self.calls[-1][1].get('Authorization'))
