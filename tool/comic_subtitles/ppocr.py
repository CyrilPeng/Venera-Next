"""Pinned PP-OCRv6 detector/recognizer pairs for offline authoring."""

import argparse
import hashlib
import sys
import tempfile
from importlib.metadata import version
from pathlib import Path
from urllib.request import urlopen

from project import require


MODEL_URL = 'https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv6'
JAPANESE = {'ja', 'jpn', 'jp', 'japan'}
MODEL_HASHES = {
    'tiny': {
        'det': 'f42c0fbd294d95eac1a550e131b277dac97462c8025fa4b6c3cec1b7894bd3d5',
        'rec': 'e16e242de5937ad92609223f19bc2aff3727ee40b095f996907c24749bad251b',
    },
    'small': {
        'det': '090f04abcd9d9a7498bc4ebf677e4cb9bdce1fe4197ddb7e529f1ef44e1ff94f',
        'rec': '6f327246b50388f3c176ae304bd95767ea6dc0c9ae92153ef8cbe210b3c14884',
    },
    'medium': {
        'det': '92078b7355007ccfffcd4c8cd441a3afd4538904d06881b29a155e1e679907c2',
        'rec': 'eef444829dbbe18d7fea59a3f6eb75647518d2b3a9568d27c92e42940204894b',
    },
}


def has_japanese(pages):
    return any(page['sourceLanguage'].split('-')[0].lower() in JAPANESE for page in pages)


def check_languages(profile, pages):
    if profile == 'tiny':
        require(not has_japanese(pages),
                'PP-OCRv6 Tiny does not support Japanese. Select --profile small or --profile medium.')
    languages = {page['sourceLanguage'].split('-')[0].lower() for page in pages}
    other = languages - JAPANESE - {'zh', 'cmn', 'zho', 'en', 'eng', 'und'}
    if other:
        from rapidocr import OCRVersion, RapidOCR

        supported = RapidOCR.list_supported_langs('rec', OCRVersion.PPOCRV6, profile)
        unlisted = sorted(other.difference(supported))
        if unlisted:
            print(f'Warning: PP-OCRv6 {profile} does not list these language codes: {", ".join(unlisted)}. '
                  'Check OCR results before translating.', file=sys.stderr)


def verify(path, expected):
    with path.open('rb') as stream:
        actual = hashlib.file_digest(stream, 'sha256').hexdigest()
    require(actual == expected, f'PP-OCRv6 SHA-256 mismatch: {path}')


def download(path, task, expected):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as handle:
        temp = Path(handle.name)
    try:
        with urlopen(f'{MODEL_URL}/{task}/{path.name}', timeout=90) as response, temp.open('wb') as output:
            while chunk := response.read(1 << 20):
                require(output.tell() + len(chunk) <= 192 << 20, 'PP-OCRv6 model exceeds size limit')
                output.write(chunk)
        verify(temp, expected)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def model_files(profile, directory, *, fetch=False):
    paths = {}
    for task, expected in MODEL_HASHES[profile].items():
        path = directory / f'PP-OCRv6_{task}_{profile}.onnx'
        if path.is_file():
            verify(path, expected)
        elif fetch:
            download(path, task, expected)
        else:
            raise ValueError(f'Missing {path}. Prepare both models with ppocr.py {profile} --model-dir DIR.')
        paths[task] = str(path.resolve(strict=True))
    return paths


def result_rows(result):
    if result.txts is None:
        return []
    return [(box.tolist(), content, float(score)) for box, content, score in
            zip(result.boxes, result.txts, result.scores, strict=True) if content.strip()]


def create_engine(profile, directory):
    import rapidocr
    from rapidocr import ModelType, OCRVersion, RapidOCR

    if directory is None:
        directory = Path(rapidocr.__file__).parent / 'models'
    paths = model_files(profile, directory)
    params = {'Global.use_cls': False, 'Global.log_level': 'error',
              'EngineConfig.onnxruntime.intra_op_num_threads': 2,
              'EngineConfig.onnxruntime.inter_op_num_threads': 1}
    for task, path in paths.items():
        prefix = task.capitalize()
        params[f'{prefix}.ocr_version'] = OCRVersion.PPOCRV6
        params[f'{prefix}.model_type'] = ModelType(profile)
        params[f'{prefix}.model_path'] = path
    pipeline = RapidOCR(params=params)

    def recognize_image(image):
        return result_rows(pipeline(image))

    name = f'rapidocr/{version("rapidocr")} PP-OCRv6/{profile}'
    for task, checksum in MODEL_HASHES[profile].items():
        name += f' {task}-sha256:{checksum}'
    return recognize_image, name


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Download and verify a PP-OCRv6 pair from RapidAI ModelScope')
    parser.add_argument('profile', choices=MODEL_HASHES)
    parser.add_argument('--model-dir', type=Path, required=True)
    args = parser.parse_args()
    try:
        for filename in model_files(args.profile, args.model_dir, fetch=True).values():
            print('Verified:', filename)
    except (OSError, ValueError) as error:
        sys.exit(str(error))
