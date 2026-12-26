"""Verify subtitle revisions and chapter archives in both directions."""

import base64
import json
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as xml
import zipfile
from pathlib import Path

from exchange import TAG, decode, encode, import_revision, pack, publish
from project import ChapterSource, digest, require
from translation import approve, confirm_manual_translation, prepare, receive


def inspect_dart(dart, repo, *arguments):
    output = subprocess.check_output([dart, str(repo / 'tool/comic_subtitles/inspect.dart'), *map(str, arguments)], cwd=repo)
    return json.loads(output)


def check_translation_revisions(dart, repo, root, images, project):
    def propose(content):
        batch, = prepare(project, 'zh-Hans', number=1, dialogue_ids=['foot'], redo=True)
        receive(project, dict(batch=batch['batch'], target='zh-Hans', items=[dict(batch['items'][0], text=content)]))
        return batch['batch']

    approve(project, 1, 'foot', propose('山下'))
    confirm_manual_translation(project, 1, 'foot', 'zh-hans', '山脚下')
    pending = propose('未确认候选')
    directory = root / 'revised'
    publish(project, directory)
    read, = inspect_dart(dart, repo, directory / 'book.acbf', directory / 'book.pages.json', root / 'reopened', 'ridge.png')
    require([row for row in read['dialogues'] if row['language'] == 'zh-Hans'] ==
            [dict(id='foot', language='zh-Hans', text='山脚下')], 'Dart did not display the last confirmed revision')
    with ChapterSource(images) as source:
        restored = import_revision(source, root / 'reopened')
    item, = restored['pages'][0]['dialogues']
    require([record['text'] for record in item['translations']['zh-Hans']] == ['山下', '山脚下'] and
            pending not in (root / 'reopened/book.pages.json').read_text(encoding='utf-8'),
            'Translated history or pending candidate isolation differs')


def check_separate_cover(dart, repo, root, original, manifest, images):
    chapter = root / 'chapter-with-cover'
    chapter.mkdir()
    subtitle_page, uncaptioned_page, cover = images
    (chapter / '10.png').write_bytes(subtitle_page)
    (chapter / '2.png').write_bytes(uncaptioned_page)
    (chapter / 'cover.png').write_bytes(cover)
    document = xml.fromstring(original)
    document.find(f'{TAG}body/{TAG}page/{TAG}image').set('href', '10.png')
    document.find(f'{TAG}meta-data/{TAG}book-info/{TAG}coverpage/{TAG}image').set('href', 'cover.png')
    revised = xml.tostring(document, encoding='utf-8')
    manifest = {**json.loads(manifest), 'acbfSha256': digest(revised)}
    (chapter / 'book.acbf').write_bytes(revised)
    (chapter / 'book.pages.json').write_text(json.dumps(manifest), encoding='utf-8')
    expected = dict(pages=[digest(uncaptioned_page), digest(subtitle_page)], cover='cover.png', coverSha256=digest(cover),
                    bindings=[dict(page=manifest['pages'][0]['id'], number=2, sha256=digest(subtitle_page))])
    dart_archive = root / 'dart-archive'
    require(inspect_dart(dart, repo, '--chapter', chapter, dart_archive) == expected, 'Initial Dart chapter differs')
    with ChapterSource(dart_archive / 'chapter.cbz') as source:
        project = import_revision(source)
    target = root / 'python-chapter.cbz'
    pack(project, target)
    extracted = root / 'reopened-chapter'
    with zipfile.ZipFile(target) as archive:
        archive.extractall(extracted)
    require(inspect_dart(dart, repo, '--chapter', extracted) == expected,
            'Dart chapter lost page order, original bytes, subtitle binding or separate cover after Python export')


def main():
    repo = Path(__file__).resolve().parents[2]
    fixtures = repo / 'spec/comic-subtitles/fixtures'
    original = (fixtures / 'editorial.acbf').read_bytes()
    manifest = (fixtures / 'editorial.pages.json').read_bytes()
    dart = shutil.which('dart')
    require(dart is not None, 'Dart SDK required')
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        images = root / 'images'
        images.mkdir()
        fixture_images = [base64.b64decode(node.text) for node in xml.parse(fixtures / 'three-pages.acbf').iter(TAG + 'binary')]
        data = fixture_images[0]
        (images / 'ridge.png').write_bytes(data)
        with ChapterSource(images) as source:
            project = decode(original, manifest, source)
        publish(project, root / 'python')
        read, = inspect_dart(dart, repo, root / 'python/book.acbf', root / 'python/book.pages.json', root / 'dart', '0001.png')
        require([area['text'] for area in read['dialogues']] == ['山の下', 'Mountain ', 'foot', 'Beneath the peak'],
                'Dart text differs')
        with ChapterSource(images) as source:
            imported = import_revision(source, root / 'dart')
        target = root / 'annotated.cbz'
        pack(imported, target)
        with ChapterSource(target) as source:
            restored = import_revision(source)
        final = encode(restored)
        expected = json.loads(manifest)
        result = json.loads(final['book.pages.json'])
        for key in ('workId', 'profile', 'requires', 'pages'):
            require(result[key] == expected[key], 'Round trip differs in ' + key)
        require(result['acbfSha256'] == digest(final['book.acbf']), 'Rewritten revision digest differs')
        require(xml.fromstring(final['book.acbf']).find(f'{TAG}body/{TAG}page/{TAG}image').get('href') == '0001.png',
                'Archive reference differs')
        pack(restored, root / 'plain.cbz', plain=True)
        for name in ('annotated.cbz', 'plain.cbz'):
            with zipfile.ZipFile(root / name) as archive:
                require(archive.read('0001.png') == data, 'Original image bytes differ')
        check_translation_revisions(dart, repo, root, images, project)
        check_separate_cover(dart, repo, root, original, manifest, fixture_images)
    print('Python → Dart → Python: editorial fields, four regions, three editions and both CBZ forms passed.')
    print('Translation revisions: latest approved text, retained history and exclusion of pending candidates passed.')
    print('Dart → Python → Dart: page order, per-image hashes, subtitle binding and separate cover passed.')


if __name__ == '__main__':
    main()
