import base64
import json
import tempfile
import unittest
import xml.etree.ElementTree as xml
import zipfile
from pathlib import Path

from exchange import TAG, decode, encode, import_revision, pack
from project import ChapterSource, digest
from translation_jobs import plan_translation


FIXTURES = Path(__file__).resolve().parents[2] / 'spec/comic-subtitles/fixtures'


class ExchangeTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.images = self.root / 'images'
        self.images.mkdir()
        self.image = base64.b64decode(xml.parse(FIXTURES / 'three-pages.acbf').find(f'.//{TAG}binary').text)
        (self.images / 'renamed.png').write_bytes(self.image)
        self.acbf = (FIXTURES / 'editorial.acbf').read_bytes()
        self.manifest = (FIXTURES / 'editorial.pages.json').read_bytes()

    def test_offline_preview_only_includes_the_two_reviewed_japanese_lines(self):
        with ChapterSource(FIXTURES / 'mountain-path-0.1.cbz') as source:
            project = import_revision(source)
        batches = plan_translation(project, 'zh-Hans', reviewed_only=True)
        self.assertEqual([(batch['page'], batch['source'], len(batch['items'])) for batch in batches],
                         [(page['id'], 'ja', 1) for page in project['pages'][:2]])
        self.assertEqual(plan_translation(project, 'zh', reviewed_only=True), [])

    def test_rename_fragments_variants_and_archives(self):
        with ChapterSource(self.images) as source:
            project = decode(self.acbf, self.manifest, source)
        self.assertEqual(project['pages'][0]['image'], 'renamed.png')
        baseline = json.loads(self.manifest)['pages']
        for plain in (False, True):
            target = self.root / f'{plain}.cbz'
            pack(project, target, plain=plain)
            with zipfile.ZipFile(target) as archive:
                self.assertEqual(archive.read('0001.png'), self.image)
                self.assertEqual('book.pages.json' in archive.namelist(), not plain)
            if not plain:
                with ChapterSource(target) as source:
                    adopted = import_revision(source)
                files = encode(adopted)
                self.assertEqual(json.loads(files['book.pages.json'])['pages'], baseline)
                root = xml.fromstring(files['book.acbf'])
                self.assertEqual([ref.get('href') for ref in root.iter(TAG + 'image')], ['0001.png', '0001.png'])
                self.assertEqual([node.text for node in root.iter(TAG + 'p')], ['山の下', 'Mountain ', 'foot', 'Beneath the peak'])

    def test_incompatible_or_inconsistent_revision_gets_rejected(self):
        with ChapterSource(self.images) as source:
            for case in json.loads((FIXTURES / 'invalid-cases.json').read_bytes()):
                manifest = json.loads(self.manifest)
                node = manifest
                for name in case['path'][:-1]:
                    node = node[name]
                node[case['path'][-1]] = case['value']
                with self.subTest(path=case['path']), self.assertRaises(ValueError):
                    decode(self.acbf, json.dumps(manifest).encode(), source)
            for key, value in [('requires', ['future']), ('acbfSha256', '0' * 64), ('extension', {'opaque': 1})]:
                manifest = {**json.loads(self.manifest), key: value}
                with self.subTest(field=key), self.assertRaises(ValueError):
                    decode(self.acbf, json.dumps(manifest).encode(), source)
            changed = self.acbf.replace(b'Mountain ', b'Mount ')
            manifest = {**json.loads(self.manifest), 'acbfSha256': digest(changed)}
            with self.assertRaisesRegex(ValueError, 'Translated text differs'):
                decode(changed, json.dumps(manifest).encode(), source)

    def test_full_chapter_order_and_separate_cover_survive_both_archives(self):
        original = self.root / 'reordered.cbz'
        with zipfile.ZipFile(FIXTURES / 'mountain-path-0.1.cbz') as fixture, zipfile.ZipFile(original, 'w') as archive:
            images = [fixture.read(name) for name in ('0003.png', '0002.png', '0001.png')]
            cover = images[0] + b'cover'
            names = ['a.png', 'b.png', 'c.png', 'front.png']
            for name, data in zip(names, [*images, cover]):
                archive.writestr(name, data)
            root = xml.fromstring(fixture.read('book.acbf'))
            root.find(f'{TAG}meta-data/{TAG}book-info/{TAG}coverpage/{TAG}image').set('href', 'front.png')
            acbf = xml.tostring(root, encoding='utf-8')
            manifest = {**json.loads(fixture.read('book.pages.json')), 'acbfSha256': digest(acbf)}
            archive.writestr('book.acbf', acbf)
            archive.writestr('book.pages.json', json.dumps(manifest))
        with ChapterSource(original) as source:
            project = import_revision(source)
        for plain in (True, False):
            output = self.root / f'complete-{plain}.cbz'
            pack(project, output, plain=plain)
            with ChapterSource(output) as restored:
                self.assertEqual(restored.names, ['0001.png', '0002.png', '0003.png', 'cover.png'])
                self.assertEqual([restored.read(name) for name in restored.names], [*images, cover])
                if not plain:
                    revised = import_revision(restored)
                    self.assertEqual(revised['coverImage'], 'cover.png')
                    self.assertEqual([page['id'] for page in revised['pages']],
                                     [page['id'] for page in reversed(project['pages'])])

    def test_changed_or_missing_unsubtitled_original_aborts_publication(self):
        extra = self.images / 'extra.png'
        extra.write_bytes(self.image + b'extra')
        with ChapterSource(self.images) as source:
            project = decode(self.acbf, self.manifest, source)
        target = self.root / 'incomplete.cbz'
        extra.write_bytes(self.image)
        with self.assertRaisesRegex(ValueError, 'bytes changed'):
            pack(project, target, plain=True)
        extra.unlink()
        with self.assertRaisesRegex(ValueError, 'missing'):
            pack(project, target)
        self.assertFalse(target.exists())
