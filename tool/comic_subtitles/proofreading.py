"""Scrollable dialogue editing and original-coordinate proofreader previews."""

import tkinter as tk
from tkinter import messagebox, simpledialog, ttk
from tkinter.scrolledtext import ScrolledText

from PIL import Image, ImageTk

from project import ChapterSource, text, verified_image


class DialogueEditor(simpledialog.Dialog):
    def __init__(self, parent, title, prompt, initialvalue, limit, allow_empty):
        self.prompt = prompt
        self.initialvalue = initialvalue
        self.limit = limit
        self.allow_empty = allow_empty
        super().__init__(parent, title)

    def body(self, master):
        reference = ScrolledText(master, width=54, height=5, wrap='char', padx=6, pady=4)
        reference.pack(fill='both', expand=True)
        reference.insert('1.0', self.prompt)
        reference.configure(state='disabled')
        self.field = ScrolledText(master, width=54, height=6, wrap='char', undo=True, padx=6, pady=4)
        self.field.pack(fill='both', expand=True, pady=(8, 0))
        self.field.insert('1.0', self.initialvalue)
        self.field.edit_reset()
        return self.field

    def buttonbox(self):
        bar = ttk.Frame(self)
        bar.pack(side='bottom', fill='x', padx=6, pady=6)
        ttk.Button(bar, text='取消', command=self.cancel).pack(side='right')
        ttk.Button(bar, text='确认 (Ctrl+Enter)', command=self.ok).pack(side='right', padx=6)
        self.bind('<Escape>', self.cancel)
        self.field.bind('<Control-Return>', self.confirm)

    def confirm(self, event):
        self.ok()
        return 'break'

    def validate(self):
        value = self.field.get('1.0', 'end-1c')
        if self.allow_empty and not value.strip():
            self.result = ''
            return True
        try:
            if len(value) > self.limit:
                raise ValueError
            self.result = text(value)
        except ValueError:
            messagebox.showerror('无法确认', f'请输入有效文字，最多 {self.limit} 字符。', parent=self)
            return False
        return True


def edit_text(title, prompt, *, parent, initialvalue='', limit=32768, allow_empty=False):
    return DialogueEditor(parent, title, prompt, initialvalue, limit, allow_empty).result


def fitted(image, canvas, *, enlarge):
    width, height = canvas.winfo_width(), canvas.winfo_height()
    if min(width, height) <= 1:
        width, height = canvas.winfo_reqwidth(), canvas.winfo_reqheight()
    scale = min(width / image.width, height / image.height)
    if not enlarge:
        scale = min(1.0, scale)
    size = (max(1, round(image.width * scale)), max(1, round(image.height * scale)))
    with image.resize(size, Image.Resampling.BILINEAR, reducing_gap=2) as resized:
        photo = ImageTk.PhotoImage(resized)
    canvas.delete('all')
    offset = ((width - size[0]) // 2, (height - size[1]) // 2)
    canvas.create_image(*offset, anchor='nw', image=photo)
    canvas.preview = photo
    return (size[0] / image.width, size[1] / image.height), offset


class PagePreview:
    def __init__(self, canvas, detail, select):
        self.canvas = canvas
        self.detail = detail
        self.select = select
        self.boxes = []
        self.selected = ()
        self.start = None
        self.original = None
        self.binding = None
        self.redraw = None
        canvas.bind('<Configure>', self.resize)
        canvas.bind('<ButtonPress-1>', self.drag_start)
        canvas.bind('<B1-Motion>', self.drag_move)
        canvas.bind('<ButtonRelease-1>', self.drag_end)
        detail.bind('<Configure>', self.draw_detail)
        detail.bind('<Button-1>', self.enlarge_detail)

    def close(self):
        if self.original is not None:
            self.original.close()
            self.original = None

    def load(self, source, page):
        binding = (source, page['id'], page['image'], page['sha256'], tuple(page['size']))
        if self.original is None or binding != self.binding:
            with ChapterSource(source) as chapter:
                image = verified_image(chapter, page)
            self.close()
            self.original = image
            self.binding = binding
        self.page = page
        self.selected = ()
        self.cancel()
        self.draw_page()
        self.draw_detail()

    def resize(self, event):
        if self.redraw:
            self.canvas.after_cancel(self.redraw)
        self.redraw = self.canvas.after(50, self.draw_page)

    def scaled(self, values):
        return [part * self.ratio[index % 2] + self.offset[index % 2] for index, part in enumerate(values)]

    def draw_page(self):
        if self.redraw:
            self.canvas.after_cancel(self.redraw)
            self.redraw = None
        if self.original is None:
            return
        self.start = None
        self.ratio, self.offset = fitted(self.original, self.canvas, enlarge=False)
        for raw in self.page['observations']:
            self.canvas.create_polygon([self.scaled(point) for point in raw['quad']], fill='', outline='#ffb454')
        for index, item in enumerate(self.page['dialogues']):
            scaled = self.scaled(item['area'])
            self.canvas.create_rectangle(*scaled, tags=('dialogue', f'box{index}'))
            self.canvas.create_text(*scaled[:2], anchor='nw', text=str(index + 1), fill='#0580a5')
        self.highlight()
        for box in self.boxes:
            self.draw_box(self.scaled(box))

    def highlight(self):
        self.canvas.itemconfigure('dialogue', outline='#47d6ff', width=2)
        for index in self.selected:
            self.canvas.itemconfigure(f'box{index}', outline='#9aff60', width=3)

    def choose(self, positions):
        if self.selected != positions:
            self.cancel()
        self.selected = positions
        self.highlight()
        self.draw_detail()

    def crop(self):
        left, top, right, bottom = self.page['dialogues'][self.selected[0]]['area']
        return self.original.crop((max(0, left - 12), max(0, top - 12), min(self.original.width, right + 12),
                                   min(self.original.height, bottom + 12)))

    def draw_detail(self, event=None):
        self.detail.delete('all')
        self.detail.preview = None
        if len(self.selected) == 1:
            with self.crop() as crop:
                fitted(crop, self.detail, enlarge=True)

    def enlarge_detail(self, event):
        if len(self.selected) != 1:
            return
        parent = self.canvas.winfo_toplevel()
        dialog = tk.Toplevel(parent)
        dialog.title('原图局部 · 调整窗口缩放，点击或 Esc 关闭')
        dialog.transient(parent)
        preview = tk.Canvas(dialog, width=min(650, int(parent.winfo_screenwidth() * .8)),
                            height=min(650, int(parent.winfo_screenheight() * .8)), background='#222', highlightthickness=0)
        preview.pack(fill='both', expand=True)
        dialog.bind('<Escape>', lambda event: dialog.destroy())
        preview.bind('<Button-1>', lambda event: dialog.destroy())
        with self.crop() as crop:
            preview.bind('<Configure>', lambda event: fitted(crop, preview, enlarge=True))
            dialog.grab_set()
            dialog.focus_set()
            dialog.wait_window()

    def cancel(self, event=None):
        self.start = None
        self.boxes.clear()
        self.canvas.delete('draft')
        self.canvas.delete('dragging')

    def draw_box(self, coordinates, tag='draft'):
        self.canvas.create_rectangle(*coordinates, outline='#91ff57', dash=(3, 3), tags=tag)

    def drag_start(self, event):
        self.start = (event.x, event.y)

    def drag_move(self, event):
        if self.start is not None:
            self.canvas.delete('dragging')
            self.draw_box((*self.start, event.x, event.y), 'dragging')

    def drag_end(self, event):
        if self.start is None:
            return
        left, right = sorted((self.start[0], event.x))
        top, bottom = sorted((self.start[1], event.y))
        self.start = None
        self.canvas.delete('dragging')
        source = [(value - self.offset[index % 2]) / self.ratio[index % 2]
                  for index, value in enumerate((left, top, right, bottom))]
        if right - left < 3 and bottom - top < 3:
            for index, item in enumerate(self.page['dialogues']):
                bounds = item['area']
                if bounds[0] <= source[0] < bounds[2] and bounds[1] <= source[1] < bounds[3]:
                    self.cancel()
                    self.select(index)
                    break
            return
        width, height = self.page['size']
        box = [max(0, round(source[0])), max(0, round(source[1])),
               min(width, round(source[2])), min(height, round(source[3]))]
        if box[0] < box[2] and box[1] < box[3]:
            self.boxes.append(box)
            self.draw_box(self.scaled(box))
