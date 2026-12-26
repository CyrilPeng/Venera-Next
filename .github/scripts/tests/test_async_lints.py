"""A new async issue must not be hidden by a fixed issue or a line shift."""

from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from report_async_lints import added_lints


class AsyncLintDiffTest(unittest.TestCase):
    def test_moved_diagnostics_and_a_replacement_with_no_net_growth(self):
        with tempfile.TemporaryDirectory() as tmp:
            old, new = Path(tmp) / 'base', Path(tmp) / 'head'
            old.mkdir()
            new.mkdir()
            path = 'task.dart'
            (old / path).write_text('one();\ntwo();\n', encoding='utf-8')
            (new / path).write_text('// comment\none();\nawait two();\nthree();\n', encoding='utf-8')
            rule = 'unawaited_futures'
            before = {(path, 1, 1, rule), (path, 2, 1, rule)}
            after = {(path, 2, 1, rule), (path, 4, 1, rule)}
            self.assertEqual(added_lints(before, after, old, new), [(path, 4, 1, rule)])

    def test_new_rule_at_the_same_position_and_new_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'task.dart').write_text('one();\n', encoding='utf-8')
            before = {('task.dart', 1, 1, 'discarded_futures')}
            after = {('task.dart', 1, 1, 'unawaited_futures'), ('new.dart', 1, 1, 'avoid_void_async')}
            self.assertEqual(added_lints(before, after, root, root), sorted(after))
