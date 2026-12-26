import unittest
from copy import deepcopy

from grouping import group_vertical_dialogues


def column(key, left, top=10, width=20, height=50, **changes):
    item = dict(id=key, text=key, area=[left, top, left + width, top + height], observations=['raw-' + key],
                direction='vertical-rl', reviewed=False, revision=1)
    item.update(changes)
    return item


class VerticalGroupingTest(unittest.TestCase):
    def test_right_to_left_chain_replaces_earliest_member_without_editing_input(self):
        before = column('前', 220)
        after = column('後', 160)
        lines = [before, column('左', 40), after, column('右', 80, top=12), column('中', 60, top=14)]
        original = deepcopy(lines)
        grouped = group_vertical_dialogues(lines)
        expected = dict(lines[3], area=[40, 10, 100, 64], text='右中左', observations=['raw-右', 'raw-中', 'raw-左'])
        self.assertEqual(grouped, [before, expected, after])
        self.assertEqual(lines, original)
        self.assertEqual(group_vertical_dialogues(grouped), grouped)

    def test_column_spacing_alignment_and_sizes_include_the_boundaries(self):
        right = column('右', 40)
        for left in (column('左', 10), column('左', 28), column('左', 26, width=14),
                     column('左', 20, height=30), column('左', 20, top=20)):
            with self.subTest(area=left['area']):
                merged, = group_vertical_dialogues([right, left])
                self.assertEqual(merged['text'], '右左')
        for left in (column('左', 9), column('左', 29), column('左', 27, width=13),
                     column('左', 20, height=29), column('左', 20, top=21), column('左', 20, top=0, height=40)):
            with self.subTest(area=left['area']):
                self.assertEqual(group_vertical_dialogues([right, left]), [right, left])

    def test_only_untouched_single_vertical_drafts_are_eligible(self):
        for changes in (dict(reviewed=True), dict(revision=2), dict(observations=[]),
                        dict(observations=['first', 'second']), dict(translations={'en': [{}]}),
                        dict(direction='horizontal-tb'), dict(direction='vertical-lr')):
            with self.subTest(changes=changes):
                lines = [column('左', 20, **changes), column('右', 40)]
                self.assertEqual(group_vertical_dialogues(lines), lines)
        self.assertEqual(group_vertical_dialogues([]), [])

    def test_ambiguous_neighbors_and_intervening_text_block_a_link(self):
        lines = [column('右', 60), column('左', 40)]
        for obstacle in (column('重', 60), column('重', 40),
                         column('広', 0, top=30, width=160, height=5, direction='horizontal-tb'),
                         column('横', 0, top=30, width=120, height=5, direction='horizontal-tb')):
            with self.subTest(obstacle=obstacle['area']):
                self.assertEqual(group_vertical_dialogues([*lines, obstacle]), [*lines, obstacle])
        below = column('横', 0, top=60, width=120, height=5, direction='horizontal-tb')
        merged, other = group_vertical_dialogues([*lines, below])
        self.assertEqual((merged['text'], other), ('右左', below))

    def test_enclosing_another_draft_keeps_whole_chain_separate(self):
        lines = [column('右', 60, height=80), column('中', 40), column('左', 20)]
        hidden = column('小', 22, top=65, width=6, height=20)
        self.assertEqual(group_vertical_dialogues([*lines, hidden]), [*lines, hidden])
        outside = column('外', 22, top=80, width=6, height=20)
        merged, other = group_vertical_dialogues([*lines, outside])
        self.assertEqual((merged['text'], other), ('右中左', outside))

    def test_text_limit_keeps_overlong_chain_as_individual_drafts(self):
        lines = [column('右', 60, text='字' * 16384), column('左', 40, text='句' * 16384)]
        merged, = group_vertical_dialogues(lines)
        self.assertEqual(len(merged['text']), 32768)
        lines.append(column('末', 20))
        self.assertEqual(group_vertical_dialogues(lines), lines)

    def test_full_page_chain_and_dense_ambiguity(self):
        lines = [column(str(index), index * 20, text='字') for index in range(8192)]
        merged, = group_vertical_dialogues(lines)
        self.assertEqual(merged['observations'], [line['observations'][0] for line in reversed(lines)])
        dense = [column(str(index), index % 2 * 20, text='字') for index in range(8192)]
        self.assertEqual(group_vertical_dialogues(dense), dense)


if __name__ == '__main__':
    unittest.main()
