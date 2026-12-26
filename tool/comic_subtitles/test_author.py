import io
import json
import tempfile
import unittest
import xml.etree.ElementTree as xml
import zipfile
from copy import deepcopy
from pathlib import Path
from unittest import mock

from PIL import Image

from exchange import TAG, decode, encode, import_revision, pack, publish
from grouping import matching_candidate, review_flags, ruby_suggestion
from ocr_jobs import OcrOptions, ocr_pages, run_ocr
from project import (ChapterSource, apply_edit, atomic_json, create_project, digest, page_at,
                     read_json, recognize, recognize_candidate, verified_image)


class AuthorTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.folder = self.root / 'pages'
        self.folder.mkdir()
        for name in ('10.png', '2.png'):
            Image.new('RGB', (80, 100), 'white').save(self.folder / name)
        self.source = self.enter_source(self.folder)
        self.project = create_project(self.source, 'ja')
        self.page = page_at(self.project, 1)

    def enter_source(self, path):
        source = ChapterSource(path).__enter__()
        self.addCleanup(source.__exit__, None, None, None)
        return source

    @staticmethod
    def engine(image):
        return [[[[1, 2], [8, 2], [8, 30], [1, 30]], '山', .86],
                [[[12, 3], [35, 3], [35, 15], [12, 15]], '下', .97]]

    def test_source_identity_order_and_orientation(self):
        self.assertEqual(self.source.names, ['2.png', '10.png'])
        buf = io.BytesIO()
        exif = Image.Exif()
        exif[274] = 6
        Image.new('RGB', (32, 16)).save(buf, 'JPEG', exif=exif)
        cbz = self.root / 'images.cbz'
        with zipfile.ZipFile(cbz, 'w') as archive:
            archive.writestr('chapter/image.jpg', buf.getvalue())
        source = self.enter_source(cbz)
        page = create_project(source, 'zh')['pages'][0]
        self.assertEqual(page['size'], [16, 32])
        self.assertEqual(page['sha256'], digest(buf.getvalue()))
        with verified_image(source, page) as image:
            self.assertEqual(image.size, (16, 32))

    def test_failure_retry_empty_and_checkpoint(self):
        recognize(self.page, self.source, mock.Mock(side_effect=RuntimeError('decoder failed')), 'fixture')
        self.assertEqual(self.page['status'], 'failed')
        dest = self.root / 'book.json'
        atomic_json(dest, self.project)
        saved = read_json(dest)
        self.assertEqual(saved['pages'][1]['status'], 'pending')
        recognize(saved['pages'][0], self.source, lambda _: [], 'fixture')
        self.assertEqual(saved['pages'][0]['status'], 'empty')
        with mock.patch('project.os.replace', side_effect=OSError), self.assertRaises(OSError):
            atomic_json(dest, saved)
        self.assertEqual(read_json(dest), self.project)
        (self.folder / '2.png').write_bytes(b'changed')
        recognize(self.page, self.source, self.engine, 'fixture')
        self.assertIn('changed', self.page['error'])

    def test_edits_preserve_raw_ids_and_lineage(self):
        recognize(self.page, self.source, self.engine, 'fixture')
        first, second = self.page['dialogues']
        self.assertEqual(first['direction'], 'vertical-rl')
        apply_edit(self.page, dict(op='edit', id=first['id'], text='山の'))
        self.assertEqual(first['revision'], 2)
        self.assertEqual(self.page['observations'][0]['text'], '山')
        apply_edit(self.page, dict(op='order', ids=[second['id'], first['id']]))
        apply_edit(self.page, dict(op='merge', ids=[first['id'], second['id']]))
        merged, = self.page['dialogues']
        self.assertEqual((merged['text'], merged['area']), ('山の下', [1, 2, 35, 30]))
        apply_edit(self.page, dict(op='split', id=merged['id'], parts=[dict(text='山の', area=first['area']),
                                                                      dict(text='下', area=second['area'])]))
        self.assertEqual(self.page['lineage'][1]['old'][0]['id'], merged['id'])
        self.assertEqual(self.page['lineage'][1]['new'], [item['id'] for item in self.page['dialogues']])
        self.assertEqual(len(self.page['observations']), 2)

    def test_vertical_columns_and_fragments_group_before_translation(self):
        def engine(image):
            return [[[[6, 4], [15, 4], [15, 36], [6, 36]], '下', .90],
                    [[[20, 23], [29, 23], [29, 39], [20, 39]], 'の', .91],
                    [[[19, 4], [28, 4], [28, 19], [19, 19]], '山', .89],
                    [[[60, 5], [69, 5], [69, 41], [60, 41]], '入口', .90]]

        def detector(image):
            return [[-3, 2, 31, 42], [56, 3, 71, 43]]

        recognize(self.page, self.source, engine, 'fixture', detector)
        right, left = self.page['dialogues']
        self.assertEqual([right['text'], left['text']], ['入口', '山の下'])
        self.assertEqual(left['area'], [0, 2, 31, 42])
        self.assertFalse(left['reviewed'])
        self.assertEqual(left['direction'], 'vertical-rl')
        self.assertEqual(left['observations'], [self.page['observations'][pos]['id'] for pos in [2, 1, 0]])
        self.assertEqual(len(self.page['observations']), 4)
        ambiguous = recognize_candidate(self.page, self.source, engine, 'new', lambda image: detector(image) * 2)
        self.assertEqual(len(ambiguous['dialogues']), 4)
        self.assertEqual(len(self.page['dialogues']), 2)
        retry = recognize_candidate(self.page, self.source, engine, 'new', detector)
        apply_edit(self.page, dict(op='accept-ocr', candidate=retry['dialogues'][1]['id'], id=left['id']))
        self.assertEqual(len(left['observations']), 6)
        self.assertEqual(len(self.page['observations']), 7)

    @staticmethod
    def vertical_engine(image):
        return [[[[10, 5], [19, 5], [19, 40], [10, 40]], 'です', .97],
                [[[20, 4], [29, 4], [29, 44], [20, 44]], '山', .92]]

    def test_vertical_mode_is_opt_in_japanese_only_and_also_applies_to_comparison(self):
        path = self.root / 'vertical.json'
        self.project['pages'][1]['sourceLanguage'] = 'zh-Hant'
        with mock.patch('ocr_jobs.create_engine', return_value=(self.vertical_engine, 'fixture')) as load:
            with self.assertRaisesRegex(ValueError, 'only one'):
                run_ocr(self.project, path, OcrOptions(vertical_groups=True, comic_detector=self.root / 'unused'))
            load.assert_not_called()
            run_ocr(self.project, path, OcrOptions(page=1))
            original = deepcopy(self.project['pages'][0])
            self.assertEqual(len(original['dialogues']), 2)
            self.assertNotIn('grouping', original['ocr'])
            run_ocr(self.project, path, OcrOptions(vertical_groups=True))
            self.assertEqual(len(self.project['pages'][1]['dialogues']), 2)
            self.assertNotIn('grouping', self.project['pages'][1]['ocr'])
            run_ocr(self.project, path, OcrOptions(page=1, redo=True, vertical_groups=True))
        self.assertEqual(read_json(path), self.project)
        primary = dict(self.project['pages'][0])
        candidate = primary.pop('ocrCandidate')
        self.assertEqual(primary, original)
        self.assertEqual(candidate['ocr']['grouping'], 'vertical-rl')
        grouped, = candidate['dialogues']
        self.assertEqual(grouped['text'], '山です')
        self.assertFalse(grouped['reviewed'])

    def test_vertical_draft_restores_original_observations_without_confirming_or_losing_provenance(self):
        with mock.patch('ocr_jobs.create_engine', return_value=(self.vertical_engine, 'fixture')):
            run_ocr(self.project, self.root / 'draft.json', OcrOptions(vertical_groups=True))
        page = self.project['pages'][0]
        grouped, = page['dialogues']
        raw = deepcopy(page['observations'])
        self.assertEqual((grouped['text'], grouped['area']), ('山です', [10, 4, 29, 44]))
        self.assertEqual(grouped['observations'], [row['id'] for row in reversed(raw)])
        self.assertFalse(grouped['reviewed'])
        op = dict(op='ungroup', id=grouped['id'])
        for changes in (dict(reviewed=True), dict(revision=2), dict(translations={'zh': [{'approved': False}]}),
                        dict(text='changed'), dict(observations=['missing', raw[0]['id']])):
            protected = dict(page, dialogues=[dict(grouped, **changes)])
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                apply_edit(protected, op)
        self.assertEqual(page['lineage'], [])
        apply_edit(page, op)
        self.assertEqual(page['observations'], raw)
        columns = page['dialogues']
        self.assertEqual([item['text'] for item in columns], ['山', 'です'])
        self.assertEqual([item['area'] for item in columns], [[20, 4, 29, 44], [10, 5, 19, 40]])
        self.assertEqual([item['observations'] for item in columns], [[raw[1]['id']], [raw[0]['id']]])
        self.assertTrue(all(not item['reviewed'] and item['direction'] == 'vertical-rl' for item in columns))
        self.assertEqual(page['lineage'], [dict(operation='split', old=[grouped], new=[item['id'] for item in columns])])
        with self.assertRaises(ValueError):
            apply_edit(page, op)
        payload = encode(self.project)
        self.assertNotIn(b'grouping', payload['book.pages.json'])
        recovered = decode(payload['book.acbf'], payload['book.pages.json'], self.source)
        self.assertEqual(recovered['pages'][0]['lineage'], page['lineage'])
        archive = self.root / 'vertical.cbz'
        pack(self.project, archive)
        restored = import_revision(self.enter_source(archive))
        self.assertEqual(restored['pages'][0]['dialogues'], columns)
        self.assertEqual(restored['pages'][0]['sha256'], page['sha256'])

    def test_restore_follows_split_successors_without_interrupting_their_columns(self):
        def engine(image):
            return [*self.vertical_engine(image),
                    [[[46, 5], [64, 5], [64, 17], [46, 17]], '次', .93],
                    [[[46, 29], [64, 29], [64, 41], [46, 41]], '終', .91]]

        recognize(self.page, self.source, engine, 'fixture', vertical_groups=True)
        first, second, last = self.page['dialogues']
        apply_edit(self.page, dict(op='ignore', ids=[second['id'], last['id']]))
        apply_edit(self.page, dict(op='ungroup', id=first['id']))
        path = self.root / 'ignored.json'
        atomic_json(path, self.project)
        restored = read_json(path)['pages'][0]
        apply_edit(restored, dict(op='restore'))
        self.assertEqual([item['text'] for item in restored['dialogues']], ['山', 'です', '次', '終'])
        self.assertEqual(restored['dialogues'][2:], [second, last])
        restored['ignored'] = [[[1, restored['dialogues'].pop(1)]]]
        apply_edit(restored, dict(op='restore'))
        self.assertEqual([item['text'] for item in restored['dialogues']], ['山', 'です', '次', '終'])

    def test_manual_split_does_not_share_new_observation_references_between_siblings(self):
        recognize(self.page, self.source, self.engine, 'fixture')
        first = self.page['dialogues'][0]
        parts = [dict(text='山', area=[1, 2, 8, 13]), dict(text='道', area=[1, 13, 8, 30])]
        apply_edit(self.page, dict(op='split', id=first['id'], parts=parts))
        candidate = recognize_candidate(self.page, self.source, self.engine, 'second')
        left, right = self.page['dialogues'][:2]
        apply_edit(self.page, dict(op='accept-ocr', id=left['id'], candidate=candidate['dialogues'][0]['id']))
        self.assertEqual(len(left['observations']), 2)
        self.assertEqual(right['observations'], first['observations'])
        self.assertEqual(len(right['observations']), 1)

    def test_ignored_ocr_is_reversible_local_and_cannot_remove_reviewed_dialogues(self):
        for page in self.project['pages']:
            recognize(page, self.source, self.engine, 'fixture')
        first, second = self.page['dialogues']
        apply_edit(self.page, dict(op='ignore', ids=[second['id'], first['id']]))
        self.assertEqual(self.page['dialogues'], [])
        dest = self.root / 'r1'
        publish(self.project, dest)
        published = read_json(dest / 'book.pages.json')['pages'][0]
        self.assertNotIn('ignored', published['editorial'])
        self.assertEqual(published['layers'], {})
        self.assertEqual(len(published['editorial']['observations']), 2)
        apply_edit(self.page, dict(op='restore'))
        self.assertEqual(self.page['dialogues'], [first, second])
        apply_edit(self.page, dict(op='edit', id=first['id']))
        second['translations'] = {'zh': [{'approved': False}]}
        for keys in ([first['id']], [second['id']], [first['id'], second['id']]):
            with self.assertRaises(ValueError):
                apply_edit(self.page, dict(op='ignore', ids=keys))
        self.assertEqual(len(self.page['dialogues']), 2)

    def test_recognition_rerun_only_changes_the_reviewed_source_on_acceptance(self):
        recognize(self.page, self.source, self.engine, 'fixture')
        original = self.page['dialogues'][0]
        apply_edit(self.page, dict(op='edit', id=original['id'], text='山の'))
        initial_id, initial_area = original['id'], original['area']
        failed = recognize_candidate(self.page, self.source, mock.Mock(side_effect=RuntimeError('model')), 'v2')
        self.assertEqual((failed['status'], self.page['status'], original['text']), ('failed', 'edited', '山の'))
        proposed = recognize_candidate(self.page, self.source, self.engine, 'v2')
        suggestion = proposed['dialogues'][0]
        failed = recognize_candidate(self.page, self.source, mock.Mock(side_effect=RuntimeError('interrupted')), 'v3')
        self.assertEqual(failed['status'], 'failed')
        self.assertEqual(self.page['ocrCandidateError']['error'], 'interrupted')
        self.assertIs(self.page['ocrCandidate'], proposed)
        self.assertEqual((original['text'], original['revision'], len(self.page['observations'])), ('山の', 2, 2))
        apply_edit(self.page, dict(op='accept-ocr', candidate=suggestion['id'], id=initial_id))
        self.assertEqual((original['text'], original['id'], original['area']), ('山', initial_id, initial_area))
        self.assertEqual(original['sourceHistory'][-1]['text'], '山の')
        self.assertEqual(len(self.page['observations']), 3)
        with self.assertRaises(ValueError):
            apply_edit(self.page, dict(op='accept-ocr', candidate=suggestion['id'], id=initial_id))

    def test_recheck_prioritizes_numbers_even_at_high_confidence_and_resumes(self):
        options = OcrOptions(recheck=True)
        recognize(self.page, self.source, self.engine, 'fixture')
        second = self.page['dialogues'][1]
        self.assertEqual(ocr_pages(self.project, options), [])
        second['text'] = '１０万円'
        self.assertEqual(review_flags(self.page), {1: ['数字']})
        self.assertEqual(ocr_pages(self.project, options), [self.page])
        self.page['ocrCandidate'] = {'status': 'failed'}
        self.assertEqual(ocr_pages(self.project, options), [self.page])
        candidate = recognize_candidate(self.page, self.source, self.engine, 'second')
        self.assertEqual(ocr_pages(self.project, options), [])
        self.assertEqual(matching_candidate(second, candidate['dialogues']), 1)
        self.assertIsNone(matching_candidate(second, candidate['dialogues'] * 2))
        self.assertIsNone(matching_candidate(second, [dict(area=[1, 2, 60, 70])]))
        apply_edit(self.page, dict(op='edit', id=second['id'], text='１００万円'))
        self.assertEqual(review_flags(self.page), {})

    def test_recheck_flags_high_confidence_amount_until_source_is_reviewed(self):
        def amount(content):
            return [[[[1, 2], [8, 2], [8, 30], [1, 30]], content, .981]]

        recognize(self.page, self.source, lambda image: amount('１０万円'), 'small')
        item, = self.page['dialogues']
        self.assertEqual(review_flags(self.page), {0: ['数字']})
        candidate = recognize_candidate(self.page, self.source, lambda image: amount('１００万円'), 'medium')
        proposal, = candidate['dialogues']
        original = deepcopy(self.page)
        self.assertEqual(review_flags(self.page), {0: ['复识数字或单位不一致']})
        self.assertEqual(self.page, original)
        reviewed = deepcopy(self.page)
        apply_edit(reviewed, dict(op='edit', id=item['id']))
        self.assertEqual(review_flags(reviewed), {})
        self.assertEqual(reviewed['dialogues'][0]['text'], '１０万円')
        apply_edit(self.page, dict(op='accept-ocr', candidate=proposal['id'], id=item['id']))
        self.assertEqual(review_flags(self.page), {})
        self.assertEqual((item['text'], item['revision']), ('１００万円', 2))
        self.assertEqual(item['sourceHistory'][0]['text'], '１０万円')

    def test_recheck_compares_quantities_in_order_and_only_in_unique_regions(self):
        recognize(self.page, self.source, self.engine, 'small')
        retry = recognize_candidate(self.page, self.source, self.engine, 'medium')
        first, second = self.page['dialogues']
        proposal, neighbor = retry['dialogues']
        retry['dialogues'].reverse()
        for source, alternative in [('３万円', '３億円'), ('２日', '２月'), ('40mg', '40g'), ('1.2%', '12%'),
                                    ('10円', '10'), ('二千円', '三千円'), ('7時から9時', '9時から7時'),
                                    ('5人と5人', '5人'), ('山道', '山道３km'), ('75歳', '年齢')]:
            with self.subTest(source=source, alternative=alternative):
                first['text'], proposal['text'] = source, alternative
                self.assertEqual(review_flags(self.page), {0: ['复识数字或单位不一致']})
        self.page['observations'][0]['confidence'] = .8
        self.assertEqual(review_flags(self.page), {0: ['复识数字或单位不一致', '低置信度']})
        neighbor['area'] = first['area']
        self.assertEqual(review_flags(self.page), {0: ['数字', '低置信度']})
        neighbor['area'] = second['area']
        second['area'] = first['area']
        self.assertEqual(review_flags(self.page), {0: ['数字', '低置信度']})

    def test_recheck_uses_the_same_overlap_threshold_on_both_axes(self):
        recognize(self.page, self.source, self.engine, 'small')
        retry = recognize_candidate(self.page, self.source, self.engine, 'medium')
        first, second = self.page['dialogues']
        first['area'], second['area'] = [0, 0, 10, 10], [40, 40, 50, 50]
        first['text'], second['text'] = '10円', '山道'
        main, neighbor = retry['dialogues']
        main['area'], neighbor['area'] = [4, 0, 14, 10], [40, 44, 50, 54]
        main['text'], neighbor['text'] = '100円', '山道２km'
        self.assertEqual(review_flags(self.page), {0: ['复识数字或单位不一致'], 1: ['复识数字或单位不一致']})
        main['area'], neighbor['area'] = [5, 0, 15, 10], [40, 45, 50, 55]
        self.assertEqual(review_flags(self.page), {0: ['数字']})

    def test_recheck_ignores_number_formatting_and_unrelated_ocr_changes(self):
        recognize(self.page, self.source, self.engine, 'small')
        first, second = self.page['dialogues']
        first['text'], second['text'] = '百万円', '万歳'
        self.assertEqual(review_flags(self.page), {0: ['数字']})
        retry = recognize_candidate(self.page, self.source, self.engine, 'medium')
        proposal = retry['dialogues'][0]
        for source, alternative in [('１，２３４，５６７ 円', '1234567円'), ('１．２ 萬円', '1.2万円'),
                                    ('7月6日です', '７ 月 ６ 日だ'), ('７５歲', '75歳'),
                                    ('１\u202f０００ ｍｇ', '1000mg'), ('１％', '1%')]:
            with self.subTest(source=source, alternative=alternative):
                first['text'], proposal['text'] = source, alternative
                self.assertEqual(review_flags(self.page), {0: ['数字']})

    def test_ocr_stop_resume_and_checkpoint_failure(self):
        path = self.root / 'project.json'
        atomic_json(path, self.project)
        progress = []
        with mock.patch('ocr_jobs.create_engine', return_value=(self.engine, 'test')) as load:
            with self.assertRaisesRegex(ValueError, 'Japanese'):
                run_ocr(self.project, path, OcrOptions(profile='tiny'))
            load.assert_not_called()
            outcome = run_ocr(self.project, path, OcrOptions(), on_progress=lambda *args: progress.append(args[:3]),
                              cancelled=lambda: bool(progress))
            self.assertEqual(progress, [(1, 2, 1)])
            self.assertEqual(outcome, dict(done=1, total=2, stopped=True, failed=0))
            first = read_json(path)
            self.assertEqual(first, self.project)
            with mock.patch('ocr_jobs.atomic_json', side_effect=OSError), self.assertRaises(OSError):
                run_ocr(self.project, path, OcrOptions())
            self.assertEqual(first, self.project)
            retry = run_ocr(self.project, path, OcrOptions())
            self.assertEqual(retry, dict(done=1, total=1, stopped=False, failed=0))
            self.assertEqual(read_json(path)['pages'][0], first['pages'][0])
            load.reset_mock()
            self.assertEqual(run_ocr(self.project, path, OcrOptions())['total'], 0)
            load.assert_not_called()

    def test_recheck_jobs_keep_primary_results_and_retry_failed_candidates_only(self):
        path = self.root / 'project.json'
        for page in self.project['pages']:
            recognize(page, self.source, self.engine, 'fixture')
            page['dialogues'][0]['text'] = '100万円'
        baseline = deepcopy(self.project)
        options = OcrOptions(profile='medium', recheck=True)
        engine = mock.Mock(side_effect=[RuntimeError('failed'), [], self.engine(None)])
        with mock.patch('ocr_jobs.create_engine', return_value=(engine, 'test-medium')):
            self.assertEqual(run_ocr(self.project, path, options)['failed'], 1)
            self.assertEqual([page['ocrCandidate']['status'] for page in self.project['pages']], ['failed', 'empty'])
            self.assertEqual(run_ocr(self.project, path, options), dict(done=1, total=1, stopped=False, failed=0))
            self.assertEqual(run_ocr(self.project, path, options)['total'], 0)
            self.assertEqual(engine.call_count, 3)
        saved = read_json(path)
        for page in saved['pages']:
            del page['ocrCandidate']
        self.assertEqual(saved, baseline)

    def test_ruby_and_low_confidence_are_flagged_without_removing_text(self):
        def engine(image):
            return [[[[20, 5], [24, 5], [24, 20], [20, 20]], 'やま', .98],
                    [[[8, 5], [20, 5], [20, 42], [8, 42]], '山道', .78]]

        recognize(self.page, self.source, engine, 'fixture', lambda image: [[4, 1, 28, 50]])
        self.assertEqual(review_flags(self.page), {0: ['低置信度', '疑似注音']})
        item, = self.page['dialogues']
        self.assertEqual(ruby_suggestion(self.page, item), '山道')
        self.assertEqual(item['text'], 'やま山道')
        self.assertIsNone(ruby_suggestion({**self.page, 'sourceLanguage': 'zh'}, item))
        for changes in (dict(reviewed=True), dict(revision=2), dict(text='校正した原文'), dict(direction='horizontal-tb'),
                        dict(observations=item['observations'] * 2), dict(observations=['unknown', 'missing'])):
            with self.subTest(changes=changes):
                self.assertIsNone(ruby_suggestion(self.page, {**item, **changes}))

    def test_ruby_suggestion_uses_positions_and_requires_an_explicit_revision(self):
        def engine(image):
            return [[[[59, 8], [67, 8], [67, 24], [59, 24]], 'やま', .98],
                    [[[44, 8], [60, 8], [60, 56], [44, 56]], '山は', .95],
                    [[[38, 8], [46, 8], [46, 24], [38, 24]], 'かわ', .93],
                    [[[21, 8], [39, 8], [39, 56], [21, 56]], '川へ', .96],
                    [[[2, 8], [20, 8], [20, 56], [2, 56]], 'やま', .96]]

        self.page['sourceLanguage'] = 'JA-JP'
        recognize(self.page, self.source, engine, 'fixture', lambda image: [[0, 0, 80, 100]])
        item, = self.page['dialogues']
        item['translations'] = {'en': [dict(batch='old', approved=True, sourceRevision=1, text='Previous')]}
        original = deepcopy(self.page)
        suggestion = ruby_suggestion(self.page, item)
        self.assertEqual(suggestion, '山は川へやま')
        self.assertEqual(self.page, original)
        apply_edit(self.page, dict(op='edit', id=item['id'], text=suggestion))
        self.assertEqual(item['revision'], 2)
        self.assertEqual(item['sourceHistory'][0]['text'], 'やま山はかわ川へやま')
        self.assertEqual(self.page['observations'], original['observations'])
        for key in ('id', 'area', 'observations', 'translations'):
            self.assertEqual(item[key], original['dialogues'][0][key])
        self.assertIsNone(ruby_suggestion(self.page, item))

    def test_ambiguous_or_detached_kana_are_not_omitted(self):
        def column(left, top, right, bottom, content):
            return [[[left, top], [right, top], [right, bottom], [left, bottom]], content, .95]

        body = column(10, 5, 30, 65, '山道を')
        guide = column(26, 6, 34, 22, 'やま')
        for label, rows in {
            'two hosts': [guide, body, column(11, 5, 30, 65, '川沿い')],
            'same pitch': [column(26, 6, 34, 46, 'やま'), body],
            'wrong side': [column(6, 6, 14, 22, 'やま'), body],
            'detached': [column(50, 6, 58, 22, 'やま'), body],
            'outside the column': [column(26, 66, 34, 82, 'やま'), body],
            'over kana': [column(26, 46, 34, 62, 'やま'), body],
            'same width': [column(26, 6, 46, 30, 'やま'), body],
            'horizontal': [column(26, 6, 34, 12, 'やま'), body],
        }.items():
            with self.subTest(label=label):
                recognize(self.page, self.source, lambda image: rows, 'fixture', lambda image: [[0, 0, 80, 100]])
                item, = self.page['dialogues']
                self.assertIsNone(ruby_suggestion(self.page, item))

    def test_detached_publication(self):
        dest = self.root / 'r1'
        with self.assertRaises(ValueError):
            publish(self.project, dest)
        for page in self.project['pages']:
            recognize(page, self.source, self.engine, 'fixture')
        publish(self.project, dest)
        acbf = (dest / 'book.acbf').read_bytes()
        manifest = json.loads((dest / 'book.pages.json').read_bytes())
        self.assertEqual(manifest['acbfSha256'], digest(acbf))
        self.assertEqual(manifest['pages'][0]['layers']['ja'], [item['id'] for item in self.page['dialogues']])
        self.assertEqual([node.text for node in xml.fromstring(acbf).iter(TAG + 'p')], ['山', '下'] * 2)
        with self.assertRaises(ValueError):
            publish(self.project, dest)

    def test_unsafe_archive_page(self):
        cbz = self.root / 'bad.cbz'
        with zipfile.ZipFile(cbz, 'w') as archive:
            archive.writestr('../page.png', b'image')
        with self.assertRaises(ValueError), ChapterSource(cbz):
            self.fail('unsafe page accepted')
