"""Start the desktop subtitle author without requiring project paths on the command line."""

import tkinter as tk
import zipfile
from pathlib import Path
from tkinter import filedialog, messagebox, ttk

from editor import open_editor
from exchange import import_revision
from project import ChapterSource, atomic_json, create_project, project_lock, read_json, require


def choose_project():
    root = tk.Tk()
    root.title('Venera Next · 漫画字幕作者工具')
    panel = ttk.Frame(root, padding=20)
    panel.pack(fill='both', expand=True)
    panel.columnconfigure((0, 1), weight=1)
    ttk.Label(panel, text='新建字幕工程').grid(row=0, column=0, sticky='w')
    language = ttk.Combobox(panel, values=['ja', 'zh-Hans', 'zh-Hant', 'en'], width=14)
    language.current(0)
    language.grid(row=0, column=1, sticky='e')
    ttk.Label(panel, text='先选择原文语言，再选择一章原图。识字在本机完成。').grid(
        row=1, column=0, columnspan=2, sticky='w', pady=(6, 12))
    selection = None

    def choose(mode):
        nonlocal selection
        if mode == 'open':
            selected = filedialog.askopenfilename(parent=root, title='打开本机工程', filetypes=[('工程', '*.json')])
        elif mode == 'folder':
            selected = filedialog.askdirectory(parent=root, title='选择一章原图目录', mustexist=True)
        else:
            selected = filedialog.askopenfilename(parent=root, title='选择单章 CBZ', filetypes=[('漫画归档', '*.cbz *.zip')])
        if not selected:
            return
        source = Path(selected)
        if mode == 'open':
            path = source
        else:
            name = source.name if mode == 'folder' else source.stem
            destination = filedialog.asksaveasfilename(parent=root, title='保存新工程（不覆盖已有文件）',
                                                      initialfile=name + '.subtitles.json', defaultextension='.json',
                                                      filetypes=[('工程', '*.json')])
            if not destination:
                return
            path = Path(destination)
            if path.exists():
                messagebox.showerror('文件已存在', '请为新工程选择未占用的文件名。', parent=root)
                return
        selection = (path, mode, source, language.get().strip())
        root.destroy()

    for index, (label, mode) in enumerate([('从图片目录新建…', 'folder'), ('从 CBZ 新建…', 'archive'),
                                          ('打开本机工程…', 'open'), ('导入 CBZ 内已有字幕…', 'import')]):
        ttk.Button(panel, text=label, command=lambda value=mode: choose(value)).grid(
            row=2 + index // 2, column=index % 2, padx=2, pady=3, sticky='ew')
    ttk.Label(panel, text='工程含原图路径和编辑历史，请保存在本机。对外分享请用导出。').grid(
        row=4, column=0, columnspan=2, sticky='w', pady=(12, 0))
    root.mainloop()
    return selection


def start():
    selection = choose_project()
    if selection is None:
        return
    path, mode, source, language = selection
    with project_lock(path):
        if mode == 'open':
            project = read_json(path)
            require(isinstance(project, dict) and project.get('version') == 1 and project.get('pages') and project.get('source'),
                    '请选择本机工程 JSON，而非字幕清单或翻译请求。')
        else:
            require(not path.exists(), '工程已存在，请选择新文件名。')
            with ChapterSource(source) as chapter:
                project = import_revision(chapter) if mode == 'import' else create_project(chapter, language)
            atomic_json(path, project)
        open_editor(project, path)


if __name__ == '__main__':
    try:
        start()
    except (KeyError, ValueError, OSError, zipfile.BadZipFile) as error:
        messagebox.showerror('无法打开工程', str(error))
