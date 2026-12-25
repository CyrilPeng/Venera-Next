"""Desktop two-pane proofreader. Original images are opened read-only."""

import tkinter as tk
import zipfile
from copy import deepcopy
from pathlib import Path
from tkinter import filedialog, messagebox, simpledialog, ttk
from tkinter.scrolledtext import ScrolledText

from exchange import pack, publish
from grouping import matching_candidate, review_flags, ruby_suggestion
from project import apply_edit, atomic_json, can_ungroup, scene_note
from proofreading import PagePreview, edit_text
from translation import (approve, candidate_hints, candidate_provider, confirm_manual_translation, current_translation,
                         keep_translation, pending_candidates, pending_translation, review_stats, target_language,
                         translation_gaps)


GAP_REASONS = {'source-changed': '原文已修改，旧译不再对应', 'missing': '回包漏句', 'duplicate': '回包 ID 重复',
               'invalid-text': '译文为空或格式无效', 'stale': '修订不符', 'conflicting-replay': '重复回包不一致',
               'restructured': '对白拆并后需要重新翻译', 'translation-changed': '译稿已变化，请重新准备',
               'note-changed': '画面备注已变化，请重新准备'}


def pending_languages(item):
    return [lang for lang in item.get('translations', {}) if pending_translation(item, lang)]


def candidate_label(batch, record):
    provider, model = candidate_provider(batch, record)
    if provider == 'manual':
        return '手工补录'
    return f'{provider} · {model}' if provider and model else '手工回包'


def open_editor(project, project_path):
    root = tk.Tk()
    root.title(project['title'] + ' · 漫画字幕校对')
    page_number = 0
    flags = {}
    gaps = {}
    translation_settings = {}
    status = tk.StringVar()
    header = ttk.Frame(root)
    header.pack(fill='x')
    status_bar = ttk.Frame(root)
    status_bar.pack(fill='x', padx=6, pady=2)
    gap_button = ttk.Button(status_bar, command=lambda: next_review('gaps'))
    ttk.Label(status_bar, textvariable=status, width=1).pack(side='left', fill='x', expand=True)
    panes = tk.PanedWindow(root, orient='horizontal', sashwidth=5, borderwidth=0)
    panes.pack(fill='both', expand=True)
    canvas = tk.Canvas(panes, width=650, height=650, highlightthickness=0, background='#333')
    side = ttk.Frame(panes)
    panes.add(canvas, minsize=260, stretch='always')
    panes.add(side, minsize=340, stretch='never')
    side.columnconfigure(0, weight=1)
    side.rowconfigure(0, weight=3, minsize=60)
    side.rowconfigure(1, weight=3, minsize=72)
    side.rowconfigure(2, weight=2, minsize=54)
    entries = ttk.Frame(side)
    entries.grid(row=0, column=0, sticky='nsew')
    listing = tk.Listbox(entries, selectmode='extended', exportselection=False, width=46, height=8)
    scrollbar = ttk.Scrollbar(entries, command=listing.yview)
    listing.configure(yscrollcommand=scrollbar.set)
    scrollbar.pack(side='right', fill='y')
    listing.pack(side='left', fill='both', expand=True)
    detail = tk.Canvas(side, height=160, width=330, background='#222', highlightthickness=0)
    detail.grid(row=1, column=0, sticky='nsew')
    detail.configure(cursor='hand2')
    details = ScrolledText(side, wrap='char', width=42, height=5, state='disabled', padx=6, pady=4)
    details.grid(row=2, column=0, sticky='nsew')
    ttk.Label(side, text='点局部图放大。Enter 校对原文，Ctrl+Enter 审译。Ctrl 多选，拆分拖两个框，Esc 清框。',
              wraplength=320).grid(row=3, column=0, sticky='ew')
    proposals = ttk.Combobox(side, state='readonly')
    proposals.grid(row=4, column=0, sticky='ew')

    def page():
        return project['pages'][page_number]

    def has_reminder(item):
        return any(candidate_hints(project, item, record) for lang in item.get('translations', {})
                   if (record := pending_translation(item, lang)))

    def show_details(lines):
        details.configure(state='normal')
        details.delete('1.0', 'end')
        details.insert('end', '\n'.join(lines))
        details.configure(state='disabled')

    def show_review_stats():
        groups = review_stats(project)
        if not groups:
            messagebox.showinfo('审校统计', '当前原文还没有带模型记录的翻译候选。手工译文和导入的确认稿不计入统计。', parent=root)
            return
        dialog = tk.Toplevel(root)
        dialog.title('本章审校统计')
        dialog.transient(root)
        body = ScrolledText(dialog, wrap='char', width=66, height=16, padx=12, pady=12)
        body.pack(fill='both', expand=True)
        body.insert('end', '按当前原文修订的模型候选计数，同一句多次重译会计多份。未选用不代表译错。\n'
                           '仅改标点或空格也计为修改；“带备注”指请求批次中至少有一条画面备注。\n')
        for group in groups:
            mode = '紧凑' if group['compact'] else '普通'
            notes = '带备注' if group['withNotes'] else '无备注'
            body.insert('end', f'\n{group["provider"]} · {group["model"]} → {group["target"]} · {mode} · {notes}\n'
                               f'原样采用 {group["unchanged"]}　修改后采用 {group["edited"]}　'
                               f'未选用 {group["notSelected"]}　待审 {group["pending"]}\n')
        body.configure(state='disabled')
        ttk.Button(dialog, text='关闭', command=dialog.destroy).pack(side='right', padx=12, pady=8)
        dialog.bind('<Escape>', lambda event: dialog.destroy())
        dialog.grab_set()
        dialog.wait_window()

    def show_selection(*args):
        positions = listing.curselection()
        preview.choose(positions)
        ruby_button.state(['disabled'])
        show_details([])
        proposals.set('')
        if len(positions) == 1:
            item = page()['dialogues'][positions[0]]
            warnings = flags.get(positions[0], [])
            lines = [' · '.join(warnings)] if warnings else []
            for lang, reason in gaps.get(item['id'], {}).values():
                lines.append(f'{lang} · 需补译：' + GAP_REASONS.get(reason, '回包异常'))
            lines.append(item['text'])
            if can_ungroup(page(), item):
                lines.append('日文竖列草稿 · 如有误并，不拖框，直接点「拆分对白」可拆回原列。')
            if note := scene_note(item):
                lines.append('画面备注（仅供选定翻译请求）：' + note)
            suggestion = ruby_suggestion(page(), item)
            if suggestion:
                lines.append('去注音建议：' + suggestion)
                ruby_button.state(['!disabled'])
            candidates = page().get('ocrCandidate', {}).get('dialogues', [])
            match = matching_candidate(item, candidates)
            if match is not None:
                proposals.current(match)
                proposal = candidates[match]['text']
                lines.append('复识一致' if proposal == item['text'] else '复识：' + proposal)
            for lang in item.get('translations', {}):
                if previous := current_translation(item, lang):
                    lines.append(f'{lang} · 已确认　{previous["text"]}')
                candidates = list(pending_candidates(item, lang))
                if candidates:
                    label = '待审校' if len(candidates) == 1 else f'待审校（共 {len(candidates)} 份，显示最新）'
                    lines.append(f'{lang} · {label}　{candidates[0]["text"]}')
                    lines.extend('提醒：' + hint for hint in candidate_hints(project, item, candidates[0]))
            show_details(lines)

    def refresh(number=None):
        nonlocal flags, gaps, page_number
        target = page_number if number is None else number
        try:
            preview.load(project['source'], project['pages'][target])
        except (ValueError, OSError, zipfile.BadZipFile) as error:
            if preview.original is None:
                raise
            messagebox.showerror('无法加载原图', str(error), parent=root)
            return False
        page_number = target
        flags = review_flags(page())
        gaps = translation_gaps(project, project['pages'])
        if gaps:
            gap_button.configure(text=f'本章需补译 {len(gaps)} 句 (Shift+F9)')
            gap_button.pack(side='right')
        else:
            gap_button.pack_forget()
        show_details([])
        ruby_button.state(['disabled'])
        listing.delete(0, 'end')
        translations = 0
        for position, item in enumerate(page()['dialogues'], 1):
            state = '✓' if item['reviewed'] else f'{len(item["observations"])}框'
            if position - 1 in flags:
                state = ' / '.join(flags[position - 1])
            reminder = has_reminder(item)
            if pending_languages(item):
                state += ' · 待审译文'
                if reminder:
                    state += ' · 提醒'
                translations += 1
            if item['id'] in gaps:
                state += ' · 需补译'
            listing.insert('end', f'{position}. [{state}] {item["text"]}')
            if position - 1 in flags or item['id'] in gaps or reminder:
                listing.itemconfigure('end', foreground='#ac4300')
        candidates = page().get('ocrCandidate', {}).get('dialogues', [])
        proposals['values'] = [f'{position}. {item["text"]} · {item["area"]}' for position, item in enumerate(candidates, 1)]
        proposals.set('')
        pending = sum(not item['reviewed'] for item in page()['dialogues'])
        ignored = sum(len(group) for group in page().get('ignored', []))
        status.set(f'{page_number + 1} / {len(project["pages"])} · {page()["status"]} · 待校对 {pending}'
                   f' · 重点 {len(flags)} · 已排除 {ignored} · 待审译文 {translations} · {page()["image"]}')
        return True

    def select(index):
        listing.selection_clear(0, 'end')
        listing.selection_set(index)
        listing.activate(index)
        listing.see(index)
        listing.focus_set()
        show_selection()

    def next_review(mode='ocr'):
        cursor = max(listing.curselection(), default=-1)
        pages = project['pages']
        for offset in range(len(pages) + 1):
            number = (page_number + offset) % len(pages)
            if mode == 'gaps':
                targets = (index for index, item in enumerate(pages[number]['dialogues']) if item['id'] in gaps)
            elif mode == 'translations':
                targets = (index for index, item in enumerate(pages[number]['dialogues']) if pending_languages(item))
            elif mode == 'reminders':
                targets = (index for index, item in enumerate(pages[number]['dialogues']) if has_reminder(item))
            else:
                targets = flags if number == page_number else review_flags(pages[number])
            for index in targets:
                if offset == 0 and index <= cursor:
                    continue
                if number != page_number and not refresh(number):
                    return
                select(index)
                return
        notices = {'ocr': '本章没有待复核的重点识别结果。', 'translations': '本章没有待审译文。',
                   'reminders': '本章各语种最新待审候选没有触发本地提醒。仍需逐句核对，请按 F9。',
                   'gaps': '本章没有翻译回包缺口或因原文修改而失效的译文。'}
        messagebox.showinfo('校对', notices[mode], parent=root)

    def process_chapter(translate):
        if translate:
            from translation_dialog import open_translation_dialog
            positions = listing.curselection()
            selection = [page()['dialogues'][index]['id'] for index in positions]
            open_translation_dialog(root, project, project_path, page_number + 1, translation_settings, dialogue_ids=selection)
            if refresh() and positions:
                select(positions[0])
                for index in positions[1:]:
                    listing.selection_set(index)
                show_selection()
        else:
            from ocr_dialog import open_ocr_dialog
            open_ocr_dialog(root, project, project_path, page_number + 1)
            refresh()

    def export(archive):
        if any(entry['status'] not in ('recognized', 'edited', 'empty') for entry in project['pages']):
            messagebox.showinfo('导出', '请先在「本地识字」中完成待处理页和失败页。', parent=root)
            return
        items = [item for entry in project['pages'] for item in entry['dialogues']]
        pending = sum(len(pending_languages(item)) for item in items)
        unchecked = sum(not item['reviewed'] for item in items)
        queued = len(project.get('translationQueue', []))
        if pending or unchecked or gaps or queued:
            reminder = f'有 {len(gaps)} 句需补译，可按 Shift+F9 定位。\n' if gaps else ''
            if queued:
                reminder += f'续译清单还有 {queued} 批未完成。\n'
            prompt = (f'有 {unchecked} 句原文未校对，{pending} 条译文待审。\n'
                      f'{reminder}导出包含未校对原文，但只带已确认的译文和历史。是否继续？')
            if not messagebox.askyesno('确认导出', prompt, parent=root, default='no'):
                return
        if archive:
            destination = filedialog.asksaveasfilename(parent=root, title='导出带字幕 CBZ（不覆盖已有文件）',
                                                      defaultextension='.cbz', filetypes=[('CBZ', '*.cbz')])
        else:
            destination = filedialog.asksaveasfilename(parent=root, title='指定新的外挂字幕目录名（不覆盖已有目录）',
                                                      initialfile='subtitles-1')
        if not destination:
            return
        try:
            if archive:
                pack(project, Path(destination), False)
            else:
                publish(project, Path(destination))
        except (ValueError, OSError, zipfile.BadZipFile) as error:
            messagebox.showerror('导出失败', str(error), parent=root)
            return
        messagebox.showinfo('导出完成', destination, parent=root)

    def move_page(delta):
        refresh(min(max(0, page_number + delta), len(project['pages']) - 1))

    def edit(action):
        boxes = preview.boxes
        selected = [page()['dialogues'][index] for index in listing.curselection()]
        operation = dict(op=action)
        if action == 'accept-ocr' and proposals.current() >= 0 and len(selected) <= 1:
            candidate_page = page()['ocrCandidate']
            suggestion = candidate_page['dialogues'][proposals.current()]
            prompt = '当前原文：' + selected[0]['text'] if selected else '新增对白'
            cleaned = ruby_suggestion(dict(candidate_page, sourceLanguage=page()['sourceLanguage']), suggestion)
            if cleaned:
                prompt += '\n复识原文：' + suggestion['text'] + '\n下方为去注音建议，请对照原图确认。'
            content = edit_text('采用识字候选', prompt, initialvalue=cleaned or suggestion['text'], parent=root)
            if not content:
                return
            operation.update(candidate=suggestion['id'], text=content)
            if selected:
                operation['id'] = selected[0]['id']
        elif action == 'ruby' and len(selected) == 1:
            suggestion = ruby_suggestion(page(), selected[0])
            if not suggestion:
                return
            prompt = '原文：' + selected[0]['text'] + '\n请对照原图确认小字确为注音。'
            content = edit_text('去注音建议', prompt, initialvalue=suggestion, parent=root)
            if not content:
                return
            operation = dict(op='edit', id=selected[0]['id'], text=content)
        elif action == 'note' and len(selected) == 1:
            item = selected[0]
            if not item['reviewed']:
                messagebox.showinfo('画面备注', '请先确认原文，再添加只用于翻译的画面备注。', parent=root)
                return
            existing = scene_note(item) or ''
            prompt = ('只写原图能确认的事实，例如说话对象、动作或付款人是否不明。'
                      '\n最多 256 字，清空并确认可移除。仅勾选“附带画面备注”才发送，不会导出到字幕。')
            content = edit_text('画面备注', prompt, initialvalue=existing, parent=root, limit=256, allow_empty=True)
            if content is None or content == existing:
                return
            operation = dict(op='note', id=item['id'], revision=item['revision'], text=content)
        elif action == 'confirm' and selected:
            selected = [item for item in selected if not item['reviewed']]
            if not selected:
                return
            prompt = f'已核对选中的 {len(selected)} 句原文（包括数字和注音），无需修改？'
            if not messagebox.askyesno('确认原文', prompt, parent=root, default='no'):
                return
        elif action == 'ignore' and selected:
            operation['ids'] = [item['id'] for item in selected]
        elif action == 'restore':
            if not page().get('ignored'):
                messagebox.showinfo('校对', '本页没有已排除的识字结果。', parent=root)
                return
        elif action in ('up', 'down') and len(selected) == 1:
            keys = [item['id'] for item in page()['dialogues']]
            index = keys.index(selected[0]['id'])
            other = index + (-1 if action == 'up' else 1)
            if not 0 <= other < len(keys):
                return
            keys[index], keys[other] = keys[other], keys[index]
            operation = dict(op='order', ids=keys)
        elif action == 'split' and not boxes and len(selected) == 1 and can_ungroup(page(), selected[0]):
            count = len(selected[0]['observations'])
            if not messagebox.askyesno('拆回识字原列', f'将这条未审草稿拆回 {count} 个独立的原始识别框？各列仍需校对。',
                                       parent=root, default='no'):
                return
            operation = dict(op='ungroup', id=selected[0]['id'])
        elif action == 'split' and len(selected) == 1 and len(boxes) >= 2:
            parts = []
            for box in boxes[-2:]:
                content = edit_text('拆分', f'第 {len(parts) + 1} 句：' + selected[0]['text'], parent=root)
                if not content:
                    return
                parts.append(dict(area=box, text=content))
            operation.update(id=selected[0]['id'], parts=parts)
        elif ((action == 'add' and boxes) or (action == 'edit' and len(selected) == 1) or
              (action == 'merge' and len(selected) >= 2)):
            initial = '' if action == 'add' else ''.join(item['text'] for item in selected)
            content = edit_text('校对', '原文：' + initial, initialvalue=initial, parent=root)
            if not content:
                return
            operation['text'] = content
            if action == 'merge':
                operation['ids'] = [item['id'] for item in selected]
            if action == 'edit':
                operation['id'] = selected[0]['id']
            if boxes and action != 'merge':
                operation['area'] = boxes[-1]
        else:
            messagebox.showinfo('校对', '请先选中相应对白或拖出所需区域。', parent=root)
            return
        candidate = deepcopy(page())
        try:
            if action == 'confirm':
                for item in selected:
                    apply_edit(candidate, dict(op='edit', id=item['id']))
            else:
                apply_edit(candidate, operation)
            pages = list(project['pages'])
            pages[page_number] = candidate
            atomic_json(project_path, {**project, 'pages': pages})
            project['pages'] = pages
            refresh()
        except (ValueError, OSError) as error:
            messagebox.showerror('校对', str(error), parent=root)

    def choose_candidate(item, lang):
        candidates = list(pending_candidates(item, lang))
        previous = current_translation(item, lang)
        dialog = tk.Toplevel(root)
        dialog.title('比较同修订译文候选 · ' + lang)
        dialog.transient(root)
        dialog.minsize(640, 360)
        dialog.columnconfigure(1, weight=1)
        dialog.rowconfigure(0, weight=1)
        choices = tk.Listbox(dialog, width=28, exportselection=False)
        choices.grid(row=0, column=0, sticky='nsew', padx=(12, 6), pady=12)
        comparison = ScrolledText(dialog, wrap='char', width=54, height=16, state='disabled', padx=8, pady=8)
        comparison.grid(row=0, column=1, sticky='nsew', padx=(6, 12), pady=12)
        actions = ttk.Frame(dialog)
        actions.grid(row=1, column=0, columnspan=2, sticky='ew', padx=12, pady=(0, 12))
        result = []

        def highlight(*args):
            selection = choices.curselection()
            if selection:
                comparison.tag_remove('chosen', '1.0', 'end')
                first, last = spans[selection[0]]
                comparison.tag_add('chosen', first, last)
                comparison.see(first)

        def choose(*args):
            selection = choices.curselection()
            if selection:
                result.append(candidates[selection[0]])
            dialog.destroy()

        def keep():
            if messagebox.askyesno('保留已确认稿', f'保留现有译文，关闭本句 {len(candidates)} 份 {lang} 候选？',
                                   default='no', parent=dialog):
                result.append(previous)
                dialog.destroy()

        spans = []
        comparison.configure(state='normal')
        comparison.tag_configure('chosen', background='#dcf0ff', foreground='#163958')
        comparison.insert('end', '原文：' + item['text'] + '\n')
        if note := scene_note(item):
            comparison.insert('end', '画面备注：' + note + '\n')
        if previous:
            comparison.insert('end', '已确认：' + previous['text'] + '\n')
            ttk.Button(actions, text='保留已确认稿…', command=keep).pack(side='left')
        for index, record in enumerate(candidates, 1):
            batch = project['batches'][record['batch']]
            label = f'{index}. {candidate_label(batch, record)}'
            choices.insert('end', label)
            comparison.insert('end', '\n')
            start = comparison.index('end-1c')
            annotated = any(row['id'] == item['id'] and 'note' in row for row in batch['items'])
            context = '本句附有备注' if annotated else '本句未附备注'
            comparison.insert('end', f'{label} · {context}\n批次：{record["batch"]}\n{record["candidate"]}\n')
            for hint in candidate_hints(project, item, record):
                comparison.insert('end', '提醒：' + hint + '\n')
            spans.append((start, comparison.index('end-1c')))
        comparison.configure(state='disabled')
        choices.bind('<<ListboxSelect>>', highlight)
        choices.bind('<Return>', choose)
        choices.bind('<Double-Button-1>', choose)
        choices.selection_set(0)
        choices.activate(0)
        highlight()
        ttk.Button(actions, text='审校选中候选…', command=choose).pack(side='right')
        ttk.Button(actions, text='取消', command=dialog.destroy).pack(side='right', padx=(0, 8))
        dialog.bind('<Escape>', lambda event: dialog.destroy())
        dialog.grab_set()
        choices.focus_set()
        dialog.wait_window()
        return result[0] if result else None

    def review_translation(manual=False, chosen=None):
        positions = listing.curselection()
        if len(positions) != 1:
            messagebox.showinfo('译文审校', '请先选中一句对白。', parent=root)
            return
        item = page()['dialogues'][positions[0]]
        languages = [chosen[0]] if chosen else pending_languages(item)
        if manual:
            existing = list(item.get('translations', {}))
            prompt = '输入目标语言，例如 zh-Hans、zh-Hant、en。手工译修不会联网。'
            if existing:
                prompt += '\n已有译本：' + '、'.join(existing)
            source = page()['sourceLanguage'].lower()
            missing = [lang for lang, reason in gaps.get(item['id'], {}).values()]
            options = [*missing, translation_settings.get('target'), *existing, 'zh-Hans', 'en']
            initial = next(value for value in options if value and value.lower() != source)
            value = simpledialog.askstring('手工译修', prompt, initialvalue=initial, parent=root)
            if value is None:
                return
            try:
                lang = target_language(project, value.strip())
                if lang.lower() == source:
                    raise ValueError('原文和目标语言不能相同。要修改原文，请使用「校对原文」。')
            except ValueError as error:
                messagebox.showerror('手工译修', str(error), parent=root)
                return
            languages = [lang]
        elif not languages:
            messagebox.showinfo('译文审校', '当前原文没有待确认译文。', parent=root)
            return
        for lang in languages:
            record = chosen[1] if chosen else pending_translation(item, lang)
            previous = current_translation(item, lang)
            keep = record is not None and record is previous
            if keep:
                content = previous['text']
            elif record:
                batch = project['batches'][record['batch']]
                initial = record['candidate']
                notes = candidate_hints(project, item, record)
                notes.insert(0, candidate_label(batch, record))
                count = sum(1 for candidate in pending_candidates(item, lang))
                if count > 1:
                    notes.insert(0, f'本句有 {count} 份候选，确认将关闭其他候选。可取消后点「比较候选…」。')
                title = '确认译文'
            else:
                initial = previous['text'] if previous else ''
                notes = ['手工译修，确认后保存为已审译文。原有确认稿保留在修订历史中。']
                title = '手工译修'
            if not keep:
                prompt = '\n'.join([*notes, '原文：' + item['text']])
                if note := scene_note(item):
                    prompt += '\n画面备注：' + note
                if previous:
                    prompt += '\n已确认：' + previous['text']
                content = edit_text(title + ' · ' + lang, prompt, initialvalue=initial, parent=root)
                if content is None:
                    continue
            pages = list(project['pages'])
            pages[page_number] = deepcopy(page())
            candidate = dict(project, pages=pages, batches=dict(project.get('batches', {})))
            try:
                if keep:
                    keep_translation(candidate, page_number + 1, item['id'], pending_translation(item, lang)['batch'])
                elif record:
                    approve(candidate, page_number + 1, item['id'], record['batch'], content)
                elif not confirm_manual_translation(candidate, page_number + 1, item['id'], lang, content):
                    return
                atomic_json(project_path, candidate)
                project.update(candidate)
                if manual:
                    translation_settings['target'] = lang
                if not refresh():
                    return
                select(positions[0])
            except (ValueError, OSError) as error:
                messagebox.showerror('译文审校', str(error), parent=root)
                return

    def compare_translation():
        positions = listing.curselection()
        if len(positions) != 1:
            messagebox.showinfo('译文审校', '请先选中一句对白。', parent=root)
            return
        item = page()['dialogues'][positions[0]]
        languages = pending_languages(item)
        if not languages:
            messagebox.showinfo('译文审校', '当前原文没有待确认译文。', parent=root)
            return
        lang = languages[0]
        if len(languages) > 1:
            selected = simpledialog.askstring('比较候选', '选择待审译本：' + '、'.join(languages), initialvalue=lang, parent=root)
            if selected is None:
                return
            lang = next((value for value in languages if value.lower() == selected.strip().lower()), None)
            if not lang:
                messagebox.showinfo('比较候选', '请选择已有的待审译本。', parent=root)
                return
        record = choose_candidate(item, lang)
        if record:
            review_translation(chosen=(lang, record))

    preview = PagePreview(canvas, detail, select)
    root.bind('<Escape>', preview.cancel)
    listing.bind('<<ListboxSelect>>', show_selection)
    listing.bind('<Double-Button-1>', lambda event: edit('edit'))
    listing.bind('<Return>', lambda event: edit('edit'))
    listing.bind('<Control-Return>', lambda event: review_translation())
    root.bind('<F8>', lambda event: next_review())
    root.bind('<F9>', lambda event: next_review('translations'))
    root.bind('<Shift-F9>', lambda event: next_review('gaps'))
    root.bind('<Control-F9>', lambda event: next_review('reminders'))
    ttk.Button(status_bar, text='审校统计…', command=show_review_stats).pack(side='right')
    ttk.Button(status_bar, text='译文提醒 (Ctrl+F9)', command=lambda: next_review('reminders')).pack(side='right')
    ttk.Button(header, text='上一页', command=lambda: move_page(-1)).pack(side='left')
    ttk.Button(header, text='下一页', command=lambda: move_page(1)).pack(side='left')
    ttk.Button(header, text='本地识字…', command=lambda: process_chapter(False)).pack(side='left')
    ttk.Button(header, text='下一处重点 (F8)', command=next_review).pack(side='left')
    ttk.Button(header, text='模型翻译…', command=lambda: process_chapter(True)).pack(side='left')
    ttk.Button(header, text='下一处待审译文 (F9)', command=lambda: next_review('translations')).pack(side='left')
    export_menu = ttk.Menubutton(header, text='导出')
    choices = tk.Menu(export_menu, tearoff=False)
    choices.add_command(label='外挂字幕目录…', command=lambda: export(False))
    choices.add_command(label='带字幕 CBZ…', command=lambda: export(True))
    export_menu.configure(menu=choices)
    export_menu.pack(side='right')
    exclusion = ttk.Frame(side)
    exclusion.grid(row=5, column=0, sticky='ew')
    ttk.Button(exclusion, text='排除未校对误识别', command=lambda: edit('ignore')).pack(side='left', fill='x', expand=True)
    ttk.Button(exclusion, text='恢复上次排除', command=lambda: edit('restore')).pack(side='left', fill='x', expand=True)
    ttk.Button(exclusion, text='画面备注…', command=lambda: edit('note')).pack(side='left', fill='x', expand=True)
    actions = ttk.Frame(side)
    actions.grid(row=6, column=0, sticky='ew')
    actions.columnconfigure((0, 1, 2), weight=1)
    for index, (label, action) in enumerate([('校对原文', 'edit'), ('新增对白', 'add'), ('采用识字候选', 'accept-ocr'),
                                            ('合并选中', 'merge'), ('上移', 'up'), ('下移', 'down'), ('拆分对白', 'split'),
                                            ('确认所选原文', 'confirm')]):
        ttk.Button(actions, text=label, command=lambda selected=action: edit(selected)).grid(
            row=index // 3, column=index % 3, sticky='ew')
    ruby_button = ttk.Button(actions, text='去注音建议…', command=lambda: edit('ruby'))
    ruby_button.grid(row=2, column=2, sticky='ew')
    review = ttk.Frame(side)
    review.grid(row=7, column=0, sticky='ew')
    ttk.Button(review, text='审校选中对白的译文', command=review_translation).pack(side='left', fill='x', expand=True)
    ttk.Button(review, text='比较候选…', command=compare_translation).pack(side='left', fill='x', expand=True)
    ttk.Button(review, text='手工译修…', command=lambda: review_translation(True)).pack(side='left', fill='x', expand=True)
    root.minsize(720, 500)
    try:
        refresh()
        root.mainloop()
    finally:
        preview.close()
