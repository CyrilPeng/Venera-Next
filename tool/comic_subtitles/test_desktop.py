import gc
import os
import sys
import tempfile
import time
import unittest
import weakref
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from PIL import Image

from project import ChapterSource, apply_edit, atomic_json, create_project, new_dialogue, read_json, recognize
from translation import approve, current_translation, pending_translation, prepare, receive


@unittest.skipUnless(sys.platform in ('win32', 'darwin') or os.environ.get('DISPLAY'), 'Requires a Tk display')
class DesktopTest(unittest.TestCase):
    @classmethod
    def tearDownClass(cls):
        gc.collect()

    def setUp(self):
        import tkinter as tk
        from tkinter import ttk
        self.tk = tk
        self.ttk = ttk
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / 'project.json'
        for number in (1, 2):
            Image.new('RGB', (100, 200), 'white').save(self.path.parent / f'{number}.png')
        with ChapterSource(self.path.parent) as source:
            self.project = create_project(source, 'ja')
        for page in self.project['pages']:
            page.update(status='recognized', dialogues=[new_dialogue('10万円', [60, 30, 90, 60], []),
                                                       new_dialogue('100万円', [10, 20, 40, 70], [])])
        atomic_json(self.path, self.project)

    def children(self, widget):
        for child in widget.winfo_children():
            yield child
            yield from self.children(child)

    @staticmethod
    def close_dialog(job):
        job.close()
        job.pool.shutdown()
        for variable, trace in job.traces:
            variable.trace_remove('write', trace)

    def exercise(self, check):
        from editor import open_editor
        from proofreading import PagePreview

        def capture(*args):
            self.preview = PagePreview(*args)
            return self.preview

        def mainloop(window):
            window.withdraw()
            self.addCleanup(window.destroy)
            errors = []
            window.report_callback_exception = lambda kind, error, trace: errors.append(error)
            widgets = list(self.children(window))
            listing = next(child for child in widgets if isinstance(child, self.tk.Listbox))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            check(window, widgets, listing, buttons)
            if errors:
                raise errors[0]

        with (mock.patch.object(self.tk.Tk, 'mainloop', mainloop), mock.patch('editor.PagePreview', capture),
              mock.patch('editor.messagebox.showerror', side_effect=AssertionError)):
            open_editor(self.project, self.path)

    def test_draft_is_cleared_on_review_jump_and_page_change(self):
        def check(window, widgets, listing, buttons):
            canvas = self.preview.canvas
            buttons['下一处重点 (F8)'].invoke()
            self.assertEqual(listing.curselection(), (0,))
            center = canvas.coords(canvas.find_withtag('box0')[0])
            start = tuple(round(value) for value in center[:2])
            self.preview.drag_start(SimpleNamespace(x=start[0], y=start[1]))
            self.preview.drag_end(SimpleNamespace(x=start[0] + 12, y=start[1] + 16))
            self.assertTrue(canvas.find_withtag('draft'))
            buttons['下一处重点 (F8)'].invoke()
            self.assertFalse(canvas.find_withtag('draft'))
            self.assertEqual(listing.curselection(), (1,))
            with mock.patch('editor.edit_text', return_value='100万円'):
                buttons['校对原文'].invoke()
            approved = read_json(self.path)['pages'][0]['dialogues'][1]
            self.assertEqual(approved['area'], [10, 20, 40, 70])
            self.assertTrue(approved['reviewed'])
            buttons['下一页'].invoke()
            self.assertFalse(canvas.find_withtag('draft'))
            self.assertEqual(listing.curselection(), ())

        self.exercise(check)

    def test_latest_pending_translation_is_reviewed_without_reopening_old_candidates(self):
        for content in ('previous', 'new'):
            batch, = prepare(self.project, 'zh', number=2, redo=True)
            receive(self.project, dict(batch=batch['batch'], target='zh', items=[dict(batch['items'][0], text=content)]))

        def check(window, widgets, listing, buttons):
            buttons['下一处待审译文 (F9)'].invoke()
            self.assertEqual(listing.curselection(), (0,))
            with mock.patch('editor.edit_text', return_value='确认稿\n第二行') as prompt:
                buttons['审校选中对白的译文'].invoke()
            self.assertEqual(prompt.call_count, 1)
            self.assertEqual(prompt.call_args.kwargs['initialvalue'], 'new')
            item = read_json(self.path)['pages'][1]['dialogues'][0]
            self.assertEqual(current_translation(item, 'zh')['text'], '确认稿\n第二行')
            with mock.patch('editor.messagebox.showinfo') as information:
                buttons['下一处待审译文 (F9)'].invoke()
                information.assert_called_once()

        self.exercise(check)

    def test_untouched_vertical_draft_can_be_restored_after_confirmation_without_dragging(self):
        def engine(image):
            return [[[[20, 5], [30, 5], [30, 75], [20, 75]], '左列', .95],
                    [[[32, 6], [42, 6], [42, 64], [32, 64]], '右列', .94]]

        with ChapterSource(self.path.parent) as source:
            recognize(self.project['pages'][0], source, engine, 'fixture', vertical_groups=True)
        atomic_json(self.path, self.project)

        def check(window, widgets, listing, buttons):
            self.assertEqual(listing.size(), 1)
            listing.selection_set(0)
            with mock.patch('editor.messagebox.askyesno', side_effect=[False, True]) as confirm:
                buttons['拆分对白'].invoke()
                self.assertEqual(confirm.call_args.kwargs['default'], 'no')
                self.assertEqual(read_json(self.path), self.project)
                self.assertEqual(listing.size(), 1)
                buttons['拆分对白'].invoke()
            self.assertEqual(listing.size(), 2)
            page = read_json(self.path)['pages'][0]
            self.assertEqual([item['text'] for item in page['dialogues']], ['右列', '左列'])
            self.assertTrue(all(not item['reviewed'] for item in page['dialogues']))
            self.assertEqual(len(page['lineage']), 1)

        self.exercise(check)

    def test_same_page_edit_reuses_verified_image_and_removes_stale_selection(self):
        first = self.project['pages'][0]['dialogues'][0]
        first['observations'] = ['raw']
        self.project['pages'][0]['observations'] = [dict(id='raw', text=first['text'], confidence=.95,
                                                       quad=[[60, 30], [90, 30], [90, 60], [60, 60]])]

        def check(window, widgets, listing, buttons):
            original = self.preview.original
            listing.selection_set(0)
            with mock.patch('proofreading.verified_image', side_effect=OSError('unavailable')) as load:
                buttons['排除未校对误识别'].invoke()
                load.assert_not_called()
                self.assertIs(self.preview.original, original)
                self.assertEqual(listing.size(), 1)
                self.assertEqual(listing.curselection(), ())
                self.assertIn('100万円', listing.get(0))
                with mock.patch('editor.messagebox.showinfo'):
                    buttons['确认所选原文'].invoke()
            remaining, = read_json(self.path)['pages'][0]['dialogues']
            self.assertFalse(remaining['reviewed'])
            self.assertEqual(self.preview.page['dialogues'], [remaining])

        self.exercise(check)

    def test_failed_page_load_keeps_the_visible_page_as_the_edit_target(self):
        def check(window, widgets, listing, buttons):
            buttons['下一处重点 (F8)'].invoke()
            with mock.patch('proofreading.verified_image', side_effect=ValueError('changed')), mock.patch(
                    'editor.messagebox.showerror') as error:
                buttons['下一页'].invoke()
                error.assert_called_once()
            self.assertEqual(listing.curselection(), (0,))
            with mock.patch('editor.edit_text', return_value='first page'):
                buttons['校对原文'].invoke()
            first, second = read_json(self.path)['pages']
            self.assertEqual(first['dialogues'][0]['text'], 'first page')
            self.assertEqual(second['dialogues'][0]['text'], '10万円')

        self.exercise(check)

    def test_manual_translation_is_local_and_cancellation_or_write_failure_keeps_the_last_revision(self):
        def check(window, widgets, listing, buttons):
            buttons['下一处重点 (F8)'].invoke()
            manual = buttons['手工译修…']
            with (mock.patch('editor.simpledialog.askstring', return_value='zh-Hans'),
                  mock.patch('editor.edit_text', side_effect=['十万日元', None, '错误修订', '十万日圆']) as edit,
                  mock.patch('translation_jobs.send') as network):
                manual.invoke()
                previous = read_json(self.path)
                self.assertEqual(current_translation(previous['pages'][0]['dialogues'][0], 'zh-Hans')['text'], '十万日元')
                manual.invoke()
                self.assertEqual(edit.call_args.kwargs['initialvalue'], '十万日元')
                self.assertEqual(self.project, previous)
                with mock.patch('editor.atomic_json', side_effect=OSError('disk full')), mock.patch('editor.messagebox.showerror') as error:
                    manual.invoke()
                    error.assert_called_once()
                self.assertEqual(self.project, previous)
                self.assertEqual(read_json(self.path), previous)
                manual.invoke()
                network.assert_not_called()
            first, second = read_json(self.path)['pages'][0]['dialogues']
            self.assertEqual([row['text'] for row in first['translations']['zh-Hans']], ['十万日元', '十万日圆'])
            self.assertNotIn('translations', second)

        self.exercise(check)

    def test_scene_note_requires_reviewed_source_and_is_saved_locally(self):
        def check(window, widgets, listing, buttons):
            buttons['下一处重点 (F8)'].invoke()
            note = buttons['画面备注…']
            self.assertIsNot(note.master, buttons['去注音建议…'].master)
            with mock.patch('editor.messagebox.showinfo') as information, mock.patch('editor.edit_text') as edit:
                note.invoke()
                information.assert_called_once()
                edit.assert_not_called()
            with mock.patch('editor.messagebox.askyesno', return_value=True), mock.patch(
                    'editor.edit_text', return_value='护士催医生帮忙') as edit:
                buttons['确认所选原文'].invoke()
                listing.selection_set(0)
                note.invoke()
                self.assertEqual(edit.call_args.kwargs['limit'], 256)
                self.assertTrue(edit.call_args.kwargs['allow_empty'])
            item = read_json(self.path)['pages'][0]['dialogues'][0]
            self.assertEqual(item['sceneNote']['text'], '护士催医生帮忙')
            self.assertEqual(item['sceneNote']['revision'], item['revision'])
            listing.selection_set(0)
            with mock.patch('editor.edit_text', return_value=''):
                note.invoke()
            self.assertNotIn('sceneNote', read_json(self.path)['pages'][0]['dialogues'][0])

        self.exercise(check)

    def test_manual_action_reviews_the_existing_candidate_and_never_discards_typed_text(self):
        first = self.project['pages'][0]['dialogues'][0]
        batch, = prepare(self.project, 'zh-Hans', number=1, dialogue_ids=[first['id']])
        receive(self.project, dict(batch=batch['batch'], target='zh-Hans', items=[dict(batch['items'][0], text='机译')]))

        def check(window, widgets, listing, buttons):
            listing.selection_set(0)
            with (mock.patch('editor.simpledialog.askstring', return_value='zh-hans'),
                  mock.patch('editor.edit_text', return_value='人工校订') as edit,
                  mock.patch('editor.messagebox.showerror', side_effect=AssertionError)):
                buttons['手工译修…'].invoke()
                self.assertEqual(edit.call_args.kwargs['initialvalue'], '机译')
            saved = read_json(self.path)['pages'][0]['dialogues'][0]
            self.assertEqual(current_translation(saved, 'zh-Hans')['text'], '人工校订')
            self.assertIsNone(pending_translation(saved, 'zh-Hans'))

        self.exercise(check)

    def test_comparison_displays_each_model_and_can_keep_the_previously_approved_version(self):
        first = self.project['pages'][0]['dialogues'][0]
        for model in ('original', 'second', 'third'):
            batch, = prepare(self.project, 'zh', number=1, dialogue_ids=[first['id']], redo=True)
            batch.update(provider='openai', model=model)
            receive(self.project, dict(batch=batch['batch'], target='zh', items=[dict(batch['items'][0], text=model)]))
            if model == 'original':
                approve(self.project, 1, first['id'], batch['batch'], '十万日元')

        def compare(dialog):
            widgets = list(self.children(dialog))
            text = next(child for child in widgets if isinstance(child, self.tk.Text)).get('1.0', 'end')
            for fragment in ('10万円', '十万日元', 'openai · second', 'openai · third'):
                self.assertIn(fragment, text)
            keep = next(child for child in widgets if isinstance(child, self.ttk.Button) and child['text'] == '保留已确认稿…')
            keep.invoke()

        def stats(dialog):
            widgets = list(self.children(dialog))
            text = next(child for child in widgets if isinstance(child, self.tk.Text)).get('1.0', 'end')
            self.assertIn('修改后采用 1', text)
            self.assertEqual(text.count('未选用 1'), 2)
            self.assertNotIn('十万日元', text)
            dialog.destroy()

        def check(window, widgets, listing, buttons):
            listing.selection_set(0)
            with (mock.patch.object(self.tk.Toplevel, 'wait_window', compare),
                  mock.patch('editor.messagebox.askyesno', return_value=True),
                  mock.patch('editor.edit_text', side_effect=AssertionError)):
                buttons['比较候选…'].invoke()
            saved = read_json(self.path)['pages'][0]['dialogues'][0]
            self.assertEqual(current_translation(saved, 'zh')['text'], '十万日元')
            self.assertIsNone(pending_translation(saved, 'zh'))
            details = next(child for child in widgets if isinstance(child, self.tk.Text)).get('1.0', 'end')
            self.assertIn('已确认', details)
            self.assertNotIn('待审校', details)
            with mock.patch.object(self.tk.Toplevel, 'wait_window', stats):
                buttons['审校统计…'].invoke()

        self.exercise(check)

    def test_missing_line_is_located_across_pages_and_the_export_warns_until_repaired(self):
        for page in self.project['pages']:
            for item in page['dialogues']:
                item['reviewed'] = True
        batch, = prepare(self.project, 'en', number=2)
        receive(self.project, dict(batch=batch['batch'], target='en', items=[dict(batch['items'][0], text='First')]))

        def check(window, widgets, listing, buttons):
            menu = next(child for child in widgets if isinstance(child, self.tk.Menu))
            with mock.patch('editor.messagebox.askyesno', return_value=False) as confirm:
                menu.invoke(0)
                self.assertIn('1 句需补译', confirm.call_args.args[1])
            gaps = buttons['本章需补译 1 句 (Shift+F9)']
            gaps.invoke()
            self.assertEqual(listing.curselection(), (1,))
            self.assertIn('需补译', listing.get(1))
            details = next(child for child in widgets if isinstance(child, self.tk.Text))
            self.assertIn('回包漏句', details.get('1.0', 'end'))
            with (mock.patch('editor.simpledialog.askstring', return_value='en') as language,
                  mock.patch('editor.edit_text', return_value='Restored')):
                buttons['手工译修…'].invoke()
                self.assertEqual(language.call_args.kwargs['initialvalue'], 'en')
            self.assertEqual(gaps.winfo_manager(), '')
            self.assertNotIn('需补译', listing.get(1))
            self.assertIn('待审译文', listing.get(0))

        self.exercise(check)

    def test_reminders_follow_latest_candidate_across_pages_and_leave_other_pending_lines_for_f9(self):
        for page_number in (1, 2):
            batch, = prepare(self.project, 'zh-Hans', number=page_number)
            rows = [dict(row, text=row['text'].replace('円', '日元')) for row in batch['items']]
            if page_number == 2:
                rows[1]['text'] = '我付了100万日元'
            receive(self.project, dict(batch=batch['batch'], target='zh-Hans', items=rows))

        def check(window, widgets, listing, buttons):
            reminder = buttons['译文提醒 (Ctrl+F9)']
            reminder.invoke()
            self.assertEqual(listing.curselection(), (1,))
            self.assertIn('提醒', listing.get(1))
            self.assertNotIn('提醒', listing.get(0))
            details = next(child for child in widgets if isinstance(child, self.tk.Text))
            self.assertIn('核对人物', details.get('1.0', 'end'))
            with mock.patch('editor.edit_text', return_value='100万日元'):
                buttons['审校选中对白的译文'].invoke()
            with mock.patch('editor.messagebox.showinfo') as notice:
                reminder.invoke()
                self.assertIn('仍需逐句核对', notice.call_args.args[1])
            buttons['下一处待审译文 (F9)'].invoke()
            self.assertEqual(listing.curselection(), (0,))
            saved = read_json(self.path)['pages'][1]['dialogues'][1]
            self.assertEqual(current_translation(saved, 'zh-Hans')['text'], '100万日元')

        self.exercise(check)

    def test_selection_is_the_default_translation_scope_and_is_retained_after_preview(self):
        for item in self.project['pages'][0]['dialogues']:
            item['reviewed'] = True

        def inspect(job):
            widgets = list(self.children(job.dialog))
            combos = [child for child in widgets if isinstance(child, self.ttk.Combobox)]
            scope = next(child for child in combos if child.get() == '所选（1 句）')
            model = next(child for child in widgets if type(child) is self.ttk.Entry)
            model.insert(0, 'demo')
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            body = next(child for child in widgets if isinstance(child, self.tk.Text))
            buttons['预览请求'].invoke()
            self.assertIn('100万円', body.get('1.0', 'end'))
            self.assertNotIn('10万円', body.get('1.0', 'end'))
            scope.set('本页（第 1 页）')
            self.assertTrue(buttons['发送翻译…'].instate(['disabled']))
            buttons['预览请求'].invoke()
            self.assertIn('10万円', body.get('1.0', 'end'))
            self.close_dialog(job)

        def check(window, widgets, listing, buttons):
            listing.selection_set(1)
            with mock.patch('dialog_job.DialogJob.wait', inspect), mock.patch('translation_jobs.send') as network:
                buttons['模型翻译…'].invoke()
                network.assert_not_called()
            self.assertEqual(listing.curselection(), (1,))
            self.assertNotIn('batches', self.project)

        self.exercise(check)

    def test_translation_preview_is_invalidated_by_target_endpoint_and_batch_size(self):
        from providers import PROVIDERS
        from translation_dialog import open_translation_dialog
        for item in self.project['pages'][0]['dialogues']:
            item['reviewed'] = True
        root = self.tk.Tk()
        root.withdraw()
        self.addCleanup(root.destroy)
        settings = {}

        def inspect(job):
            dialog = job.dialog
            widgets = list(self.children(dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            combo = [child for child in widgets if isinstance(child, self.ttk.Combobox)]
            inputs = [child for child in widgets if type(child) is self.ttk.Entry]
            key = next(child for child in inputs if child.cget('show'))
            endpoint = next(child for child in inputs if child.get().startswith('https://'))
            model = inputs[0]
            model.insert(0, 'fake-model')
            key.insert(0, 'fake-key')
            buttons['预览请求'].invoke()
            send = buttons['发送翻译…']
            self.assertFalse(send.instate(['disabled']))
            compact = next(child for child in widgets if isinstance(child, self.ttk.Checkbutton) and child['text'] == '紧凑模式')
            compact.invoke()
            self.assertTrue(send.instate(['disabled']))
            buttons['预览请求'].invoke()
            preview = next(child for child in widgets if isinstance(child, self.tk.Text)).get('1.0', 'end')
            self.assertIn('L1', preview)
            self.assertNotIn(self.project['pages'][0]['dialogues'][0]['id'], preview)
            glossary = self.path.parent / 'glossary.json'
            atomic_json(glossary, {'10万円': '十万日元', '無関係': '不可发送'})
            with mock.patch('translation_dialog.filedialog.askopenfilename', return_value=str(glossary)):
                buttons['选择 JSON…'].invoke()
            buttons['预览请求'].invoke()
            body = next(child for child in widgets if isinstance(child, self.tk.Text))
            self.assertIn('不可发送', body.get('1.0', 'end'))
            match = next(child for child in widgets if isinstance(child, self.ttk.Checkbutton) and child['text'] == '仅本批命中词')
            match.invoke()
            self.assertTrue(send.instate(['disabled']))
            buttons['预览请求'].invoke()
            self.assertIn('十万日元', body.get('1.0', 'end'))
            self.assertNotIn('不可发送', body.get('1.0', 'end'))
            target = next(child for child in combo if child.get() == 'zh-Hans')
            target.set('en')
            self.assertTrue(send.instate(['disabled']))
            buttons['预览请求'].invoke()
            size = next(child for child in combo if child.get() == '24')
            size.set('1')
            self.assertTrue(send.instate(['disabled']))
            protocol = next(child for child in combo if child.get() == PROVIDERS['openai'])
            protocol.set(PROVIDERS['gemini'])
            self.assertEqual(key.get(), '')
            self.assertIn('generateContent', endpoint.get())
            buttons['预览请求'].invoke()
            self.assertFalse(send.instate(['disabled']))
            send.invoke()
            key.insert(0, 'fake-key')
            endpoint.delete(0, 'end')
            self.assertEqual(key.get(), '')
            self.assertTrue(send.instate(['disabled']))
            self.close_dialog(job)

        with (mock.patch('dialog_job.DialogJob.wait', inspect),
              mock.patch('translation_dialog.messagebox.askyesno', return_value=False),
              mock.patch('translation_dialog.messagebox.showerror', side_effect=AssertionError),
              mock.patch('translation_jobs.send') as send):
            open_translation_dialog(root, self.project, self.path, 1, settings)
            send.assert_not_called()
        self.assertNotIn('fake-key', str(settings))
        self.assertNotIn('glossary.json', str(settings))
        self.assertNotIn('batches', self.project)

    def test_repair_mode_shows_only_requested_gaps_for_the_chosen_language(self):
        from translation_dialog import open_translation_dialog
        window = self.tk.Tk()
        window.withdraw()
        self.addCleanup(window.destroy)
        for page in self.project['pages']:
            for item in page['dialogues']:
                item['reviewed'] = True
        batch, = prepare(self.project, 'en', number=2)
        receive(self.project, dict(batch=batch['batch'], target='en', items=[dict(batch['items'][0], text='First')]))

        def inspect(job):
            widgets = list(self.children(job.dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            combos = [child for child in widgets if isinstance(child, self.ttk.Combobox)]
            scope = next(child for child in combos if child.get().startswith('本页'))
            mode = next(child for child in combos if child.get() == '待译及补缺')
            target = next(child for child in combos if child.get() == 'zh-Hans')
            scope.set('整章')
            mode.set('仅补缺')
            buttons['预览请求'].invoke()
            self.assertIn('没有已知缺口', job.status.get())
            self.assertTrue(buttons['发送翻译…'].instate(['disabled']))
            target.set('en')
            buttons['预览请求'].invoke()
            self.assertIn('共 1 批、1 句', job.status.get())
            body = next(child for child in widgets if isinstance(child, self.tk.Text)).get('1.0', 'end')
            self.assertIn(batch['items'][1]['id'], body)
            self.assertNotIn(batch['items'][0]['id'], body)
            mode.set('重新翻译')
            self.assertTrue(buttons['发送翻译…'].instate(['disabled']))
            self.close_dialog(job)

        with mock.patch('dialog_job.DialogJob.wait', inspect), mock.patch('translation_jobs.send') as post:
            open_translation_dialog(window, self.project, self.path, 1, {'model': 'demo'})
            post.assert_not_called()

    def test_gateway_preview_and_send_use_the_same_full_url_and_reset_consent_when_switching_modes(self):
        from translation_dialog import open_translation_dialog
        root = self.tk.Tk()
        root.withdraw()
        self.addCleanup(root.destroy)
        first = self.project['pages'][0]['dialogues'][0]
        first['reviewed'] = True
        base = 'http://127.0.0.1:3456/v1'
        url = base + '/chat/completions'
        settings = {'model': 'custom/translator'}

        def inspect(job):
            widgets = list(self.children(job.dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            mode = next(child for child in widgets if isinstance(child, self.ttk.Combobox) and child.get() == '完整地址')
            key = next(child for child in widgets if type(child) is self.ttk.Entry and child.cget('show'))
            endpoint = next(child for child in widgets if type(child) is self.ttk.Entry and child.get().startswith('https://'))
            notes = next(child for child in widgets if isinstance(child, self.ttk.Checkbutton) and child['text'] == '附带画面备注')
            preview = buttons['预览请求']
            send = buttons['发送翻译…']
            key.insert(0, 'fake-key')
            notes.invoke()
            preview.invoke()
            self.assertFalse(send.instate(['disabled']))
            mode.set('基础地址')
            self.assertEqual(endpoint.get(), 'https://api.openai.com/v1')
            self.assertEqual(key.get(), '')
            self.assertTrue(notes.instate(['!selected']))
            self.assertTrue(send.instate(['disabled']))
            endpoint.delete(0, 'end')
            endpoint.insert(0, base)
            preview.invoke()
            body = next(child for child in widgets if isinstance(child, self.tk.Text))
            self.assertTrue(body.get('1.0', 'end').startswith('POST ' + url + '\n'))
            send.invoke()
            self.close_dialog(job)

        with (mock.patch('dialog_job.DialogJob.wait', inspect), mock.patch('dialog_job.DialogJob.run') as submit,
              mock.patch('translation_dialog.messagebox.askyesno', return_value=True) as confirm):
            open_translation_dialog(root, self.project, self.path, 1, settings)
        self.assertTrue(settings['use_base'])
        self.assertEqual(settings['endpoint'], base)
        self.assertEqual(submit.call_args.kwargs['endpoint'], url)
        self.assertEqual(submit.call_args.kwargs['allowed'], url)
        self.assertEqual(submit.call_args.kwargs['api_key'], '')
        self.assertIn(url, confirm.call_args.args[1])
        self.assertIn('不发送密钥', confirm.call_args.args[1])
        self.assertNotIn('fake-key', str(settings))

    def test_protocol_changes_keep_custom_bases_but_never_reuse_a_full_custom_endpoint(self):
        from providers import PROVIDERS
        from translation_dialog import open_translation_dialog

        root = self.tk.Tk()
        root.withdraw()
        self.addCleanup(root.destroy)
        self.project['pages'][0]['dialogues'][0]['reviewed'] = True
        base = 'http://localhost:7654/gateway/v1'
        settings = {'model': 'translator', 'endpoint': base + '/chat/completions'}

        def inspect(job):
            widgets = list(self.children(job.dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            combos = [child for child in widgets if isinstance(child, self.ttk.Combobox)]
            protocol = next(child for child in combos if child.get() == PROVIDERS['openai'])
            mode = next(child for child in combos if child.get() == '完整地址')
            endpoint = next(child for child in widgets if type(child) is self.ttk.Entry and child.get().startswith(base))
            key = next(child for child in widgets if type(child) is self.ttk.Entry and child.cget('show'))
            notes = next(child for child in widgets if isinstance(child, self.ttk.Checkbutton) and child['text'] == '附带画面备注')
            mode.set('基础地址')
            self.assertEqual(endpoint.get(), base)
            key.insert(0, 'test-only')
            notes.invoke()
            buttons['预览请求'].invoke()
            self.assertFalse(buttons['发送翻译…'].instate(['disabled']))
            protocol.set(PROVIDERS['responses'])
            self.assertEqual(endpoint.get(), base)
            self.assertEqual(key.get(), '')
            self.assertTrue(notes.instate(['!selected']))
            self.assertTrue(buttons['发送翻译…'].instate(['disabled']))
            buttons['预览请求'].invoke()
            body = next(child for child in widgets if isinstance(child, self.tk.Text))
            self.assertIn('POST ' + base + '/responses', body.get('1.0', 'end'))
            mode.set('完整地址')
            self.assertEqual(endpoint.get(), base + '/responses')
            protocol.set(PROVIDERS['anthropic'])
            self.assertEqual(endpoint.get(), '')
            self.assertTrue(buttons['发送翻译…'].instate(['disabled']))
            self.assertEqual(body.get('1.0', 'end').strip(), '')
            self.close_dialog(job)

        with mock.patch('dialog_job.DialogJob.wait', inspect):
            open_translation_dialog(root, self.project, self.path, 1, settings)

    def test_saved_queue_preview_and_confirmation_use_only_remaining_batches(self):
        from translation_dialog import open_translation_dialog
        from translation_jobs import plan_translation
        root = self.tk.Tk()
        root.withdraw()
        self.addCleanup(root.destroy)
        remaining = plan_translation(self.project, 'en', number=2, reviewed_only=False, context=2)
        self.project['translationQueue'] = remaining
        self.project['translationQueueCompact'] = True

        def inspect(job):
            widgets = list(self.children(job.dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            buttons['预览续译（1 批）'].invoke()
            preview = next(child for child in widgets if isinstance(child, self.tk.Text)).get('1.0', 'end')
            self.assertIn(remaining[0]['batch'], preview.replace('-', ''))
            self.assertIn('L1', preview)
            buttons['发送翻译…'].invoke()
            self.close_dialog(job)

        with (mock.patch('dialog_job.DialogJob.wait', inspect), mock.patch('dialog_job.DialogJob.run') as submit,
              mock.patch('translation_dialog.messagebox.askyesno', return_value=True) as confirm):
            open_translation_dialog(root, self.project, self.path, 1, {'model': 'demo'})
        self.assertEqual(submit.call_args.args[3], remaining)
        self.assertTrue(submit.call_args.kwargs['remember'])
        self.assertTrue(submit.call_args.kwargs['compact'])
        self.assertIn('→ en', confirm.call_args.args[1])
        self.assertIn('相邻页', confirm.call_args.args[1])

    def test_resume_requires_fresh_note_consent_and_clearing_cancels_the_authorized_preview(self):
        from translation_dialog import open_translation_dialog
        from translation_jobs import plan_translation

        root = self.tk.Tk()
        root.withdraw()
        self.addCleanup(root.destroy)
        page = self.project['pages'][0]
        first = page['dialogues'][0]
        apply_edit(page, dict(op='edit', id=first['id']))
        apply_edit(page, dict(op='note', id=first['id'], revision=1, text='敏感画面备注'))
        self.project['translationQueue'] = plan_translation(self.project, 'en', number=1, include_notes=True)
        settings = dict(model='demo', include_notes=True)

        def inspect(job):
            widgets = list(self.children(job.dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            notes = next(child for child in widgets if isinstance(child, self.ttk.Checkbutton) and child['text'] == '附带画面备注')
            body = next(child for child in widgets if isinstance(child, self.tk.Text))
            timeout = next(child for child in widgets if isinstance(child, self.ttk.Spinbox))
            endpoint = next(child for child in widgets if type(child) is self.ttk.Entry and child.get().startswith('https://'))
            resume = buttons['预览续译（1 批）']
            send = buttons['发送翻译…']
            clear = buttons['清除续译清单']
            self.assertTrue(notes.instate(['!selected']))
            resume.invoke()
            self.assertNotIn('敏感画面备注', body.get('1.0', 'end'))
            self.assertIn('本次不含画面备注', job.status.get())
            notes.invoke()
            self.assertTrue(send.instate(['disabled']))
            resume.invoke()
            self.assertIn('敏感画面备注', body.get('1.0', 'end'))
            self.assertIn('将附带 1 条画面备注', job.status.get())
            with mock.patch('translation_dialog.messagebox.askyesno', return_value=False) as confirm:
                send.invoke()
                self.assertIn('将附带 1 条画面备注', confirm.call_args.args[1])
            endpoint.insert('end', '/new')
            self.assertTrue(notes.instate(['!selected']))
            resume.invoke()
            timeout.set('300')
            self.assertTrue(send.instate(['disabled']))
            resume.invoke()
            self.assertEqual(settings['timeout'], 300)
            with mock.patch('translation_dialog.messagebox.askyesno', return_value=True):
                clear.invoke()
                send.invoke()
            for button in (resume, send, clear):
                self.assertTrue(button.instate(['disabled']))
            self.assertEqual(body.get('1.0', 'end-1c'), '')
            self.close_dialog(job)

        with (mock.patch('dialog_job.DialogJob.wait', inspect), mock.patch('dialog_job.DialogJob.run') as submit,
              mock.patch('translation_dialog.messagebox.showerror', side_effect=AssertionError)):
            open_translation_dialog(root, self.project, self.path, 1, settings)
            submit.assert_not_called()
        self.assertNotIn('translationQueue', read_json(self.path))

    def test_translation_summary_reports_only_metered_saved_batches(self):
        from translation_dialog import open_translation_dialog

        gc.collect()
        for item in self.project['pages'][0]['dialogues']:
            item['reviewed'] = True
        window = self.tk.Tk()
        window.withdraw()
        self.addCleanup(window.destroy)
        notices = []
        statuses = []

        def inspect(job):
            statuses.append(weakref.ref(job.status))
            widgets = list(self.children(job.dialog))
            buttons = {child.cget('text'): child for child in widgets if isinstance(child, self.ttk.Button)}
            buttons['预览请求'].invoke()
            buttons['发送翻译…'].invoke()
            deadline = time.monotonic() + 5
            while job.running and time.monotonic() < deadline:
                window.update()
                time.sleep(0.005)
            self.assertFalse(job.running)
            self.assertEqual(buttons['清除续译清单'].instate(['disabled']), not self.project.get('translationQueue'))
            notices.append(job.status.get())
            self.close_dialog(job)

        def answer(batch, *args, usage, **kwargs):
            if not notices:
                raise ValueError('offline failure')
            if batch['items'][0]['text'] == '10万円':
                usage.update(inputTokens=82, outputTokens=36)
            return dict(batch=batch['batch'], target=batch['target'], items=[dict(batch['items'][0], text='译文')]), 800

        with (mock.patch('dialog_job.DialogJob.wait', inspect), mock.patch('translation_jobs.send', answer),
              mock.patch('translation_dialog.messagebox.showerror') as error,
              mock.patch('translation_dialog.messagebox.askyesno', return_value=True)):
            for expected in ('翻译中断', '翻译完成'):
                open_translation_dialog(window, self.project, self.path, 1, {'model': 'demo', 'batch_size': 1})
                self.assertIn(expected, notices[-1])
                self.assertIsNone(statuses[-1](), 'Closed jobs must release Tk variables on the UI thread')
            error.assert_called_once()
        self.assertIn('1.6 秒', notices[1])
        self.assertIn('输入 82 / 输出 36 tokens', notices[1])
        self.assertIn('仅 1/2 批报告', notices[1])

    def test_translation_minimum_fits_the_options_and_protocol_at_high_scaling(self):
        from translation_dialog import open_translation_dialog

        window = self.tk.Tk()
        window.withdraw()
        self.addCleanup(window.destroy)
        scaling = window.tk.call('tk', 'scaling')

        def inspect(job):
            dialog = job.dialog
            widgets = list(self.children(dialog))
            combos = [child for child in widgets if isinstance(child, self.ttk.Combobox)]
            protocol = next(child for child in combos if child.get().startswith('OpenAI'))
            size = next(child for child in combos if child.get() == '24')
            compact = next(child for child in widgets if isinstance(child, self.ttk.Checkbutton) and child['text'] == '紧凑模式')
            width, height = dialog.minsize()
            self.assertGreaterEqual(height, 385)
            for control in (protocol, size, compact):
                self.assertGreaterEqual(width, control.master.winfo_reqwidth() + 24)
            self.close_dialog(job)

        try:
            window.tk.call('tk', 'scaling', 1.67)
            with mock.patch('dialog_job.DialogJob.wait', inspect):
                open_translation_dialog(window, self.project, self.path, 1)
        finally:
            window.tk.call('tk', 'scaling', scaling)
