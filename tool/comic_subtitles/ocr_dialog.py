"""Choose local PP-OCRv6 models and monitor per-page recognition."""

import tkinter as tk
from pathlib import Path
from tkinter import filedialog, messagebox, ttk
from tkinter.scrolledtext import ScrolledText

from dialog_job import DialogJob
from ocr_jobs import OcrOptions, ocr_pages, run_ocr
from ppocr import MODEL_HASHES, has_japanese


def open_ocr_dialog(parent, project, project_path, page_number):
    dialog = tk.Toplevel(parent)
    dialog.title('本地识字 · PP-OCRv6')
    dialog.minsize(570, 340)
    dialog.transient(parent)
    panel = ttk.Frame(dialog, padding=12)
    panel.pack(fill='both', expand=True)
    form = ttk.Frame(panel)
    form.pack(fill='x')
    form.columnconfigure(1, weight=1)

    chapter = '本章初识 / 继续'
    current = f'本页初识 / 重试（第 {page_number} 页）'
    recheck = '本章重点复识'
    redo = f'本页复识（第 {page_number} 页）'
    scope = tk.StringVar(dialog, chapter)
    profile = tk.StringVar(dialog, 'small')
    model_dir = tk.StringVar(dialog)
    detector = tk.StringVar(dialog)
    vertical_groups = tk.BooleanVar(dialog, any(page.get('ocr', {}).get('grouping') == 'vertical-rl'
                                              for page in project['pages']))
    hint = tk.StringVar(dialog)
    status = tk.StringVar(dialog, '每页自动保存。点击停止后，当前页仍将处理完毕。')

    def change_scope(*args):
        selection = scope.get()
        profile.set('medium' if selection in (recheck, redo) else 'small')
        if selection == recheck:
            hint.set('只复识有未校对重点且缺少候选或复识失败的页。保留原稿，候选须手动采用。')
        elif selection == redo:
            hint.set('重新生成本页候选，不改原稿。采用候选前请对照原图。')
        else:
            hint.set('仅处理待识别和失败的页。已完成初识的页请使用复识。')

    def browse(variable):
        if variable is model_dir:
            path = filedialog.askdirectory(parent=dialog, title='选择包含检测与识别模型的目录', mustexist=True)
        else:
            path = filedialog.askopenfilename(parent=dialog, title='选择 RT-DETR 分组器', filetypes=[('ONNX', '*.onnx')])
        if path:
            if variable is detector:
                vertical_groups.set(False)
            variable.set(path)

    ttk.Label(form, text='范围').grid(row=0, column=0, sticky='w')
    ttk.Combobox(form, textvariable=scope, values=[chapter, current, recheck, redo], state='readonly',
                 width=28).grid(row=0, column=1, sticky='ew')
    ttk.Label(form, text='模型档位').grid(row=0, column=2, padx=8)
    ttk.Combobox(form, textvariable=profile, values=list(MODEL_HASHES), state='readonly',
                 width=10).grid(row=0, column=3, sticky='ew')
    ttk.Label(form, textvariable=hint).grid(row=1, column=0, columnspan=4, sticky='w', pady=6)
    for row, (label, variable) in enumerate([('模型目录（选填）', model_dir), ('RT-DETR 分组器（选填）', detector)], 2):
        ttk.Label(form, text=label).grid(row=row, column=0, sticky='w', padx=(0, 8))
        ttk.Entry(form, textvariable=variable).grid(row=row, column=1, columnspan=2, sticky='ew', pady=3, padx=(0, 8))
        ttk.Button(form, text='选择…', command=lambda value=variable: browse(value)).grid(row=row, column=3, sticky='ew')
    vertical_button = ttk.Checkbutton(form, text='日文竖列归组（无需额外模型，未审草稿可拆回原列）', variable=vertical_groups)
    vertical_button.grid(row=4, column=0, columnspan=4, sticky='w', pady=(4, 0))
    ttk.Label(panel, text='仅用本地文件，不联网下载。模型目录留空可用随包 Small，Tiny 不支持日文。\n'
                          '竖列归组与 RT-DETR 二选一，也可都不用。建议初识和复识采用相同分组方式。').pack(fill='x', pady=6)
    log = ScrolledText(panel, wrap='char', width=74, height=9, state='disabled', padx=8, pady=6)
    log.tag_configure('failure', foreground='#ac4300')
    actions = ttk.Frame(panel)
    actions.pack(side='bottom', fill='x')
    ttk.Label(panel, textvariable=status).pack(side='bottom', fill='x', pady=6)
    log.pack(fill='both', expand=True)
    progress = ttk.Progressbar(actions)
    progress.pack(side='left', fill='x', expand=True)

    def record(line, failed=False):
        log.configure(state='normal')
        log.insert('end', line + '\n', 'failure' if failed else '')
        log.see('end')
        log.configure(state='disabled')

    def update(done, total, number, result):
        progress['value'] = done
        label = '正在停止' if job.stopping.is_set() else '识字中'
        status.set(f'{label} · 已保存 {done}/{total} 页 · 第 {number} 页')
        state = result['status']
        summary = {'recognized': '已识别', 'empty': '未检出文字', 'failed': '失败'}[state]
        detail = ' · ' + result['error'] if result.get('error') else ''
        record(f'第 {number} 页 · {summary} · {result["elapsedMs"]} ms{detail}', state == 'failed')

    def finish(task):
        error = task.exception()
        if error is not None:
            if isinstance(error, ImportError):
                reason = '请在当前 Python 环境安装识字依赖：\npython -m pip install -r tool/comic_subtitles/requirements.txt'
            elif isinstance(error, (OSError, ValueError)):
                reason = str(error)[:500]
            else:
                reason = '识字任务遇到意外错误，请检查模型文件及运行环境。'
            status.set('识字中断。已保存的页可继续校对。')
            record(reason, True)
            messagebox.showerror('识字中断', reason, parent=dialog)
            return
        result = task.result()
        label = '已停止' if result['stopped'] else '识字完成'
        status.set(f'{label} · 已处理 {result["done"]}/{result["total"]} 页 · 失败 {result["failed"]} 页')
        if result['failed']:
            log.see('failure.first')

    def start():
        selection = scope.get()
        directory = model_dir.get().strip()
        grouping = detector.get().strip()
        if grouping and vertical_groups.get():
            status.set('请选择一种分组方式：清空 RT-DETR 路径或取消勾选日文竖列归组。')
            return
        options = OcrOptions(profile=profile.get(), model_dir=Path(directory) if directory else None,
                             comic_detector=Path(grouping) if grouping else None,
                             vertical_groups=vertical_groups.get(),
                             page=page_number if selection in (current, redo) else None,
                             redo=selection == redo, recheck=selection == recheck)
        try:
            pending = ocr_pages(project, options)
        except ValueError:
            status.set('本页尚未完成初识，请先选择「本页初识 / 重试」。')
            return
        if not pending:
            status.set('本章没有需要重点复识的页。' if options.recheck else '所选范围没有待识别或失败的页。')
            return
        if options.vertical_groups and not has_japanese(pending):
            status.set('所选页没有日文。请取消「日文竖列归组」再识字。')
            return
        if options.profile == 'tiny' and has_japanese(pending):
            messagebox.showerror('无法使用 Tiny', '待处理页中有日文。Tiny 不支持日文，请改用 Small 或 Medium。', parent=dialog)
            return
        if options.redo and 'ocrCandidate' in pending[0]:
            warning = f'第 {page_number} 页已有复识候选。继续将在本次成功后替换旧候选，原稿不变。是否继续？'
            if not messagebox.askyesno('替换复识候选', warning, default='no', parent=dialog):
                return
        log.configure(state='normal')
        log.delete('1.0', 'end')
        grouping_label = '日文竖列归组' if options.vertical_groups else ('RT-DETR 分组' if grouping else '逐框')
        record(f'{selection} · PP-OCRv6 {options.profile} · {grouping_label} · 共 {len(pending)} 页')
        progress.configure(value=0, maximum=len(pending))
        status.set('正在加载本地模型…')
        job.run(run_ocr, project, project_path, options, on_progress=update, on_finish=finish)

    start_button = ttk.Button(actions, text='开始识字', command=start)
    start_button.pack(side='left', padx=(8, 0))
    job = DialogJob(dialog, actions, status, [*form.winfo_children(), start_button])
    job.watch(scope, change_scope)
    change_scope()
    job.wait()
