"""Preview and authorize model translation without blocking the proofreader."""

import tkinter as tk
from collections import Counter
from pathlib import Path
from tkinter import filedialog, messagebox, ttk
from tkinter.scrolledtext import ScrolledText

from dialog_job import DialogJob
from project import json_bytes, read_json
from providers import BASE_URLS, ENDPOINTS, PROVIDERS, RESOURCES, checked_timeout, provider_payload, resolve_endpoint
from translation_jobs import clear_translation_queue, plan_translation, resume_translation, run_translation, usage_summary


def open_translation_dialog(parent, project, project_path, page_number, settings=None, *, dialogue_ids=None):
    if settings is None:
        settings = {}
    dialog = tk.Toplevel(parent)
    dialog.title('模型翻译')
    dialog.transient(parent)
    panel = ttk.Frame(dialog, padding=12)
    panel.pack(fill='both', expand=True)
    form = ttk.Frame(panel)
    form.pack(fill='x')
    form.columnconfigure((1, 3), weight=1)
    options = ttk.Frame(panel)
    options.pack(fill='x', pady=6)
    preview_bar = ttk.Frame(panel)
    preview_bar.pack(fill='x', pady=6)
    body = ScrolledText(panel, wrap='char', width=80, height=13, state='disabled', padx=8, pady=6)
    status = tk.StringVar(dialog, '先预览请求。只发送文字，不发送图片；开启上下文后可能包含相邻页文字。')
    notice = ttk.Label(panel, textvariable=status, wraplength=575)
    actions = ttk.Frame(panel)
    actions.pack(side='bottom', fill='x')
    notice.pack(side='bottom', fill='x', pady=6)
    body.pack(fill='both', expand=True)
    progress = ttk.Progressbar(actions)
    progress.pack(side='left', fill='x', expand=True)

    previous = settings.get('provider', 'openai')
    protocol = tk.StringVar(dialog, PROVIDERS[previous])
    was_base = settings.get('use_base', False)
    address_mode = tk.StringVar(dialog, '基础地址' if was_base else '完整地址')
    defaults = BASE_URLS if was_base else ENDPOINTS
    endpoint = tk.StringVar(dialog, settings.get('endpoint', defaults[previous]))
    model = tk.StringVar(dialog, settings.get('model', ''))
    secret = tk.StringVar(dialog)
    target = tk.StringVar(dialog, settings.get('target', 'zh-Hans'))
    glossary = tk.StringVar(dialog)
    matching_terms = tk.BooleanVar(dialog, settings.get('matching_terms', False))
    include_notes = tk.BooleanVar(dialog, False)
    timeout = tk.StringVar(dialog, str(settings.get('timeout', 90)))
    current_page = f'本页（第 {page_number} 页）'
    selected_lines = f'所选（{len(dialogue_ids)} 句）' if dialogue_ids else None
    scopes = [current_page, '整章']
    if selected_lines:
        scopes.insert(0, selected_lines)
    scope = tk.StringVar(dialog, scopes[0])
    reviewed = tk.BooleanVar(dialog, True)
    modes = ['待译及补缺', '仅补缺', '重新翻译']
    mode = tk.StringVar(dialog, modes[0])
    context = tk.IntVar(dialog, 0)
    batch_size = tk.IntVar(dialog, settings.get('batch_size', 24))
    compact = tk.BooleanVar(dialog, settings.get('compact', project.get('translationQueueCompact', False)))
    batches = []
    service = {}
    counts = None
    resuming = False
    skipped = []

    def browse():
        path = filedialog.askopenfilename(parent=dialog, title='选择术语表', filetypes=[('JSON', '*.json')])
        if path:
            glossary.set(path)

    def field(row, column, label, widget, span=1):
        ttk.Label(form, text=label).grid(row=row, column=column, sticky='w', padx=(0, 8))
        widget.grid(row=row, column=column + 1, columnspan=span, sticky='ew', padx=(0, 8), pady=3)

    provider_ids = {name: key for key, name in PROVIDERS.items()}
    field(0, 0, '接口', ttk.Combobox(form, textvariable=protocol, values=list(provider_ids), state='readonly', width=28))
    field(0, 2, '模型名', ttk.Entry(form, textvariable=model))
    ttk.Combobox(form, textvariable=address_mode, values=['完整地址', '基础地址'], state='readonly', width=11).grid(
        row=1, column=0, sticky='w', padx=(0, 8))
    ttk.Entry(form, textvariable=endpoint).grid(row=1, column=1, columnspan=3, sticky='ew', padx=(0, 8), pady=3)
    field(2, 0, '密钥（可选，不保存）', ttk.Entry(form, textvariable=secret, show='•', exportselection=False))
    field(2, 2, '目标语言', ttk.Combobox(form, textvariable=target, values=['zh-Hans', 'zh-Hant', 'en', 'ja', 'ko']))
    field(3, 0, '术语表（可选）', ttk.Entry(form, textvariable=glossary), 2)
    term_options = ttk.Frame(form)
    term_options.grid(row=3, column=3, sticky='e', padx=(0, 8))
    ttk.Checkbutton(term_options, text='仅本批命中词', variable=matching_terms).pack(side='left', padx=(0, 6))
    ttk.Button(term_options, text='选择 JSON…', command=browse).pack(side='left')
    ttk.Combobox(options, textvariable=scope, values=scopes, state='readonly', width=16).pack(side='left')
    ttk.Checkbutton(options, text='仅已校对原文', variable=reviewed).pack(side='left', padx=12)
    ttk.Combobox(options, textvariable=mode, values=modes, state='readonly', width=10).pack(side='left')
    ttk.Label(options, text='前后各').pack(side='left', padx=(12, 4))
    ttk.Combobox(options, textvariable=context, values=list(range(5)), state='readonly', width=3).pack(side='left')
    ttk.Label(options, text='句 · 每批最多').pack(side='left', padx=4)
    ttk.Combobox(options, textvariable=batch_size, values=list(range(1, 25)), state='readonly', width=3).pack(side='left')
    ttk.Label(options, text='句').pack(side='left', padx=4)
    ttk.Label(options, text='超时（秒）').pack(side='left', padx=(8, 0))
    ttk.Spinbox(options, textvariable=timeout, from_=10, to=900, increment=10, width=4).pack(side='left')
    ttk.Checkbutton(term_options, text='附带画面备注', variable=include_notes).pack(side='left', padx=(8, 0))

    def display(content):
        body.configure(state='normal')
        body.delete('1.0', 'end')
        body.insert('end', content)
        body.configure(state='disabled')

    def invalidate(*args):
        batches.clear()
        service.clear()
        selection.set('')
        selection.configure(values=(), state='disabled')
        send_button.state(['disabled'])
        progress['value'] = 0
        display('')
        status.set('请预览后核对接收地址与正文。开启上下文后可能包含相邻页文字。')

    def change_address(*args):
        nonlocal previous, was_base
        provider = provider_ids[protocol.get()]
        base = address_mode.get() == '基础地址'
        address = endpoint.get().strip()
        if address == (BASE_URLS if was_base else ENDPOINTS)[previous]:
            address = (BASE_URLS if base else ENDPOINTS)[provider]
        elif not was_base:
            resource = RESOURCES[previous]
            address = address.removesuffix(resource) if base and address.endswith(resource) else ''
        elif not base and address:
            address = address.rstrip('/') + RESOURCES[provider]
        previous, was_base = provider, base
        endpoint.set(address)
        if not address:
            status.set('请按当前接口重新填写地址。自定义完整地址不会跨接口复用。')
        elif base:
            status.set('基础地址需包含版本（如 /v1）。预览时会补全接口路径，自定义网关可能向上游转发文字。')

    def show_batch(*args):
        position = selection.current()
        if position >= 0:
            payload = provider_payload(batches[position], service['model'], service['provider'], compact=service['compact'])
            display('POST ' + service['allowed'] + '\n\n' + json_bytes(payload).decode('utf-8'))

    def note_notice():
        count = sum('note' in row for batch in batches for row in batch['items'])
        if count:
            return f'将附带 {count} 条画面备注。'
        if include_notes.get() or (resuming and any('note' in row for batch in project.get('translationQueue', [])
                                                    for row in batch['items'])):
            return '本次不含画面备注。'
        return ''

    def preview(resume=False):
        nonlocal resuming, skipped
        invalidate()
        resuming = resume
        skipped = []
        provider = provider_ids[protocol.get()]
        name = model.get().strip()
        address = endpoint.get().strip()
        try:
            if not name or not address:
                raise ValueError('请填写模型名和' + address_mode.get() + '。')
            if not timeout.get().strip().isdecimal():
                raise ValueError('超时必须是 10～900 秒的整数。')
            seconds = checked_timeout(int(timeout.get()))
            use_base = address_mode.get() == '基础地址'
            allowed = resolve_endpoint(provider, name, base_url=address) if use_base else resolve_endpoint(provider, name, address)
            if resume:
                batches.extend(resume_translation(project, skipped=skipped, include_notes=include_notes.get()))
            else:
                path = glossary.get().strip()
                batches.extend(plan_translation(project, target.get().strip(), number=None if scope.get() == '整章' else page_number,
                                                dialogue_ids=dialogue_ids if scope.get() == selected_lines else None,
                                                glossary=read_json(Path(path)) if path else None,
                                                redo=mode.get() == '重新翻译', gaps_only=mode.get() == '仅补缺',
                                                matching_terms=matching_terms.get(),
                                                include_notes=include_notes.get(),
                                                context=context.get(), reviewed_only=reviewed.get(), batch_size=batch_size.get()))
            if not batches:
                detail = skipped_detail() if skipped else ''
                empty = '所选范围内没有需要翻译的对白。'
                if mode.get() == '仅补缺':
                    empty = '此语言在所选范围内没有已知缺口。未请求过的对白请改用「待译及补缺」。'
                status.set(('没有可续译的批次。' if resume else empty) + detail)
                return
            for batch in batches:
                provider_payload(batch, name, provider, compact=compact.get())
            service.update(provider=provider, endpoint=allowed, model=name, allowed=allowed, compact=compact.get(), timeout=seconds)
            settings.update(provider=provider, endpoint=address, use_base=use_base, model=name, target=batches[0]['target'],
                            batch_size=batch_size.get(), compact=compact.get(), matching_terms=matching_terms.get(),
                            timeout=seconds)
            pages = {page['id']: index for index, page in enumerate(project['pages'], 1)}
            choices = [f'{index} / {len(batches)} 批 · 第 {pages[batch["page"]]} 页 · {len(batch["items"])} 句'
                       for index, batch in enumerate(batches, 1)]
            selection.configure(values=choices, state='readonly')
            selection.current(0)
            show_batch()
        except (OSError, ValueError) as error:
            invalidate()
            messagebox.showerror('预览失败', str(error), parent=dialog)
            return
        note = '续译沿用保存的范围、术语和目标，前后文已重新核对。' if resume else f'{mode.get()}。可切换批次查看正文，审校后才发布。'
        skipped_note = skipped_detail()
        count = sum(len(batch['items']) for batch in batches)
        status.set(f'{batches[0]["target"]} · 共 {len(batches)} 批、{count} 句。{note_notice()}{note}{skipped_note}')
        send_button.state(['!disabled'])

    def skipped_detail():
        if not skipped:
            return ''
        labels = {'received': '已接收', 'source-changed': '原文变化', 'translation-changed': '译稿变化',
                  'note-changed': '备注变化', 'restructured': '对白拆并'}
        counts = Counter(row['reason'] for row in skipped)
        detail = '、'.join(f'{labels.get(reason, reason)} {count} 条' for reason, count in counts.items())
        return f' 跳过：{detail}。'

    def progress_notice(label, done, total, accepted, issues, *, final=False):
        progress['value'] = done
        detail = ''
        if issues:
            reports = [project['batches'][batch['batch']]['issues'] for batch in batches[:done]]
            unknown = sum(bool(key) and reason == 'unknown' for report in reports for key, reason in report.items())
            malformed = sum(report.get('') == 'unknown' for report in reports)
            if unknown:
                detail += f' · 已忽略 {unknown} 个未知 ID'
            if malformed:
                detail += ' · 已忽略无法识别的回包行'
            missing = issues - unknown - malformed
            if missing:
                detail += f' · {missing} 句需复核，关闭后按 Shift+F9 定位'
        if final and done:
            usage = usage_summary(project['batches'][batch['batch']] for batch in batches[:done])
            detail += f'\n已保存批次耗时 {usage["elapsedMs"] / 1000:.1f} 秒'
            if usage['reportedBatches']:
                detail += f' · 输入 {usage["inputTokens"]} / 输出 {usage["outputTokens"]} tokens'
                if usage['reportedBatches'] < done:
                    detail += f'（仅 {usage["reportedBatches"]}/{done} 批报告）'
            else:
                detail += ' · 服务未报告用量'
        status.set(f'{label} · {done}/{total} 批 · 已保存 {accepted} 句候选{detail}')

    def update(*values):
        nonlocal counts
        counts = values
        progress_notice('正在停止' if job.stopping.is_set() else '翻译中', *counts)

    def finish(task):
        update_resume()
        error = task.exception()
        if error is not None:
            progress_notice('翻译中断，请检查失败原因', *counts, final=True)
            reason = str(error) if isinstance(error, (ValueError, OSError)) else '翻译任务遇到意外错误。'
            if secret.get().strip():
                reason = reason.replace(secret.get().strip(), '***')
            messagebox.showerror('翻译中断', reason[:500], parent=dialog)
        else:
            result = task.result()
            if result['issues']:
                label = '回包异常，已暂停，请预览续译' if project.get('translationQueue') else '请求结束，请核对回包异常'
            else:
                label = '已停止' if result['stopped'] else '翻译完成'
            progress_notice(label, result['done'], result['total'], result['accepted'], result['issues'], final=True)

    def send():
        nonlocal counts
        context_warning = '已开启前后文，可能包含相邻页文字。\n' if any('context' in batch for batch in batches) else ''
        if notice_text := note_notice():
            context_warning += notice_text + '\n'
        if resuming:
            context_warning += '续译使用上次未完成的批次，以预览为准。\n'
            if skipped:
                context_warning += f'预览跳过 {len(skipped)} 条已处理或已变化的对白，发送清单不包含它们。\n'
        elif project.get('translationQueue'):
            context_warning += '新任务会替换上次的续译清单，可能重复计费。如要续译，请取消并点「预览续译」。\n'
        count = sum(len(batch['items']) for batch in batches)
        credential = '使用本窗口输入的密钥' if secret.get().strip() else '不发送密钥'
        prompt = (f'将按预览向以下地址发送 {len(batches)} 批、{count} 句文字，可能产生费用：\n\n{service["allowed"]}\n\n'
                  f'{protocol.get()} · {service["model"]} → {batches[0]["target"]}\n'
                  f'{credential}。网关可能向上游转发文字。\n{context_warning}是否确认发送？')
        if not messagebox.askyesno('确认发送', prompt, default='no', parent=dialog):
            return
        send_button.state(['disabled'])
        counts = (0, len(batches), 0, 0)
        progress.configure(value=0, maximum=len(batches))
        status.set(f'翻译中 · 0/{len(batches)} 批。停止将在当前批次结束后生效。')
        resume_button.state(['disabled'])
        clear_button.state(['disabled'])
        job.run(run_translation, project, project_path, batches, **service, api_key=secret.get().strip(), remember=True,
                on_progress=update, on_finish=finish)

    def update_resume():
        count = len(project.get('translationQueue', []))
        resume_button.configure(text=f'预览续译（{count} 批）')
        resume_button.state(['!disabled' if count else 'disabled'])
        clear_button.state(['!disabled' if count else 'disabled'])

    def clear_queue():
        count = len(project.get('translationQueue', []))
        if not count:
            return
        if not messagebox.askyesno('清除续译清单', f'只清除 {count} 批未完成清单，不删除已保存候选和确认稿。是否继续？',
                                   default='no', parent=dialog):
            return
        try:
            clear_translation_queue(project, project_path)
        except (OSError, ValueError) as error:
            messagebox.showerror('清除失败', str(error), parent=dialog)
            return
        invalidate()
        update_resume()
        status.set('已清除续译清单，已保存候选和确认稿不变。')

    preview_button = ttk.Button(preview_bar, text='预览请求', command=preview)
    preview_button.pack(side='left')
    resume_button = ttk.Button(preview_bar, command=lambda: preview(True))
    resume_button.pack(side='left', padx=(8, 0))
    clear_button = ttk.Button(preview_bar, text='清除续译清单', command=clear_queue, state='disabled')
    clear_button.pack(side='left', padx=(8, 0))
    update_resume()
    compact_button = ttk.Checkbutton(preview_bar, text='紧凑模式', variable=compact)
    compact_button.pack(side='left', padx=(8, 0))
    selection = ttk.Combobox(preview_bar, state='disabled')
    selection.pack(side='left', fill='x', expand=True, padx=(8, 0))
    selection.bind('<<ComboboxSelected>>', show_batch)
    send_button = ttk.Button(actions, text='发送翻译…', command=send, state='disabled')
    send_button.pack(side='left', padx=(8, 0))
    controls = [*form.winfo_children(), *term_options.winfo_children(), *options.winfo_children(), preview_button,
                compact_button]
    job = DialogJob(dialog, actions, status, controls)
    for variable in (endpoint, model, secret, target, glossary, matching_terms, include_notes, scope, reviewed, mode,
                     context, batch_size, compact, timeout):
        job.watch(variable, invalidate)
    job.watch(protocol, change_address)
    job.watch(address_mode, change_address)
    job.watch(endpoint, lambda *args: secret.set(''))
    job.watch(endpoint, lambda *args: include_notes.set(False))
    dialog.update_idletasks()
    min_width = max(620, 24 + max(bar.winfo_reqwidth() for bar in (form, options, preview_bar)))
    min_height = form.winfo_reqheight() + options.winfo_reqheight() + preview_bar.winfo_reqheight()
    min_height += actions.winfo_reqheight() + 3 * notice.winfo_reqheight() + 128
    dialog.minsize(min_width, max(385, min_height))
    job.wait()
    secret.set('')
