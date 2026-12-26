"""Run one checkpointed authoring task at a time in a modal Tk window."""

from concurrent.futures import ThreadPoolExecutor
from queue import SimpleQueue
from threading import Event
from tkinter import ttk


class DialogJob:
    def __init__(self, dialog, actions, status, controls):
        self.dialog = dialog
        self.status = status
        self.traces = []
        self.running = False
        self.stopping = Event()
        self.pool = ThreadPoolExecutor(max_workers=1)
        self.stop = ttk.Button(actions, text='停止', command=self.close, state='disabled')
        self.stop.pack(side='left', padx=(8, 0))
        close = ttk.Button(actions, text='关闭', command=self.close)
        close.pack(side='left', padx=(8, 0))
        self.controls = [*controls, close]
        dialog.bind('<Escape>', self.close)
        dialog.protocol('WM_DELETE_WINDOW', self.close)

    def watch(self, variable, callback):
        self.traces.append((variable, variable.trace_add('write', callback)))

    def close(self, *args):
        if self.running:
            self.stopping.set()
            self.stop.state(['disabled'])
            self.status.set('正在停止，请等待当前任务保存进度后再关闭。')
        else:
            self.dialog.destroy()

    def set_running(self, running):
        self.running = running
        for widget in self.controls:
            widget.state(['disabled' if running else '!disabled'])
        self.stop.state(['!disabled' if running else 'disabled'])

    def run(self, operation, *args, on_progress, on_finish, **kwargs):
        self.stopping.clear()
        updates = SimpleQueue()
        task = self.pool.submit(operation, *args, **kwargs, cancelled=self.stopping.is_set,
                                on_progress=lambda *values: updates.put(values))
        self.set_running(True)
        self._poll(task, updates, on_progress, on_finish)

    def _poll(self, task, updates, on_progress, on_finish):
        finished = task.done()
        while not updates.empty():
            on_progress(*updates.get())
        if not finished:
            self.dialog.after(80, self._poll, task, updates, on_progress, on_finish)
            return
        try:
            on_finish(task)
        finally:
            self.set_running(False)

    def wait(self):
        parent = self.dialog.master
        previous_close = parent.protocol('WM_DELETE_WINDOW')
        parent.protocol('WM_DELETE_WINDOW', 'bell')
        try:
            if parent.winfo_viewable() and not self.dialog.winfo_viewable():
                self.dialog.wait_visibility()
            self.dialog.grab_set()
            self.dialog.focus_set()
            self.dialog.wait_window()
        finally:
            self.stopping.set()
            self.pool.shutdown()
            for variable, trace in self.traces:
                variable.trace_remove('write', trace)
            parent.protocol('WM_DELETE_WINDOW', previous_close)
