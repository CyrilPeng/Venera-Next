import io
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from ppocr import MODEL_HASHES, check_languages, create_engine, model_files, result_rows
from project import digest


class PPOCRTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)

    def test_japanese_is_blocked_before_processing_a_mixed_tiny_batch(self):
        pages = [dict(sourceLanguage='zh-Hant'), dict(sourceLanguage='JA-jp')]
        check_languages('tiny', pages[:1])
        with self.assertRaisesRegex(ValueError, 'Japanese'):
            check_languages('tiny', pages)
        check_languages('small', pages)
        check_languages('medium', pages)

    def test_unlisted_language_codes_warn_once_without_switching_models(self):
        module = mock.Mock()
        module.RapidOCR.list_supported_langs.return_value = ['en', 'fr']
        pages = [dict(sourceLanguage=language) for language in ['fr-CA', 'zh-Hans', 'ko-KR', 'ko']]
        with mock.patch.dict('sys.modules', rapidocr=module), mock.patch('sys.stderr', new_callable=io.StringIO) as warnings:
            check_languages('small', pages)
            self.assertIn('codes: ko.', warnings.getvalue())
        module.RapidOCR.list_supported_langs.assert_called_once_with('rec', module.OCRVersion.PPOCRV6, 'small')
        module.RapidOCR.assert_not_called()

    def test_missing_and_mismatched_weights_never_trigger_a_download_during_ocr(self):
        with mock.patch('ppocr.urlopen') as fetch:
            with self.assertRaisesRegex(ValueError, 'Missing'):
                model_files('small', self.folder)
            (self.folder / 'PP-OCRv6_det_small.onnx').write_bytes(b'incomplete')
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                model_files('small', self.folder)
            fetch.assert_not_called()

    def test_explicit_download_only_installs_verified_files_and_can_resume(self):
        hashes = {'det': digest(b'detection'), 'rec': digest(b'recognition')}
        with mock.patch.dict(MODEL_HASHES, tiny=hashes), mock.patch('ppocr.urlopen') as fetch:
            fetch.side_effect = [io.BytesIO(b'detection'), io.BytesIO(b'bad'), io.BytesIO(b'recognition')]
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                model_files('tiny', self.folder, fetch=True)
            self.assertEqual([path.name for path in self.folder.iterdir()], ['PP-OCRv6_det_tiny.onnx'])
            paths = model_files('tiny', self.folder, fetch=True)
            self.assertEqual(model_files('tiny', self.folder), paths)
            self.assertEqual(fetch.call_count, 3)
            self.assertEqual(Path(paths['rec']).read_bytes(), b'recognition')

    def test_all_profiles_pin_both_stages_and_disable_non_v6_classifier(self):
        module = mock.Mock(ModelType=lambda profile: profile)
        with mock.patch.dict('sys.modules', rapidocr=module), mock.patch('ppocr.version', return_value='test'):
            for profile in ('tiny', 'small', 'medium'):
                with self.subTest(profile=profile):
                    hashes = {task: digest(task.encode()) for task in ('det', 'rec')}
                    for task in hashes:
                        (self.folder / f'PP-OCRv6_{task}_{profile}.onnx').write_bytes(task.encode())
                    with mock.patch.dict(MODEL_HASHES, {profile: hashes}):
                        engine, name = create_engine(profile, self.folder)
                    params = module.RapidOCR.call_args.kwargs['params']
                    self.assertFalse(params['Global.use_cls'])
                    self.assertIn('PP-OCRv6/' + profile, name)
                    for task in hashes:
                        prefix = task.capitalize()
                        self.assertEqual(params[prefix + '.ocr_version'], module.OCRVersion.PPOCRV6)
                        self.assertEqual(params[prefix + '.model_type'], profile)
                        self.assertTrue(params[prefix + '.model_path'].endswith(f'{task}_{profile}.onnx'))
                    module.RapidOCR.return_value.return_value = SimpleNamespace(txts=None)
                    self.assertEqual(engine(None), [])

    def test_native_results_preserve_quadrilaterals_and_reject_missing_scores(self):
        quad = [[1, 3], [2, 2], [3, 6], [2, 7]]
        box = mock.Mock()
        box.tolist.return_value = quad
        result = SimpleNamespace(boxes=[box, box], txts=['夏雲', ' '], scores=[.97, .8])
        self.assertEqual(result_rows(result), [(quad, '夏雲', .97)])
        result.scores = [.97]
        with self.assertRaises(ValueError):
            result_rows(result)
