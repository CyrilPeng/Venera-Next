"""Resumable local recognition and non-destructive comparison for one chapter."""

from dataclasses import dataclass
from pathlib import Path

from grouping import review_flags, text_detector
from ppocr import check_languages, create_engine, has_japanese
from project import ChapterSource, atomic_json, digest, page_at, recognize, recognize_candidate, require


@dataclass(frozen=True)
class OcrOptions:
    profile: str = 'small'
    model_dir: Path | None = None
    comic_detector: Path | None = None
    page: int | None = None
    redo: bool = False
    recheck: bool = False
    vertical_groups: bool = False


def ocr_pages(project, options):
    require(not (options.vertical_groups and options.comic_detector), 'Choose only one OCR grouping method')
    require(not options.redo or options.page is not None, 'Choose one page for OCR comparison')
    if options.recheck:
        require(options.page is None, 'Use either recheck or a single page')
        return [page for page in project['pages'] if page['status'] in ('recognized', 'edited') and
                page.get('ocrCandidate', {}).get('status') in (None, 'failed') and review_flags(page)]
    pages = [page_at(project, options.page)] if options.page is not None else project['pages']
    if options.redo:
        require(pages[0]['status'] in ('empty', 'recognized', 'edited'), 'Run the initial OCR first')
        return pages
    return [page for page in pages if page['status'] in ('pending', 'failed')]


def run_ocr(project, project_path, options, *, on_progress=None, cancelled=None):
    pending = ocr_pages(project, options)
    total = len(pending)
    if not pending or (cancelled and cancelled()):
        return dict(done=0, total=total, failed=0, stopped=bool(total))
    check_languages(options.profile, pending)
    engine, name = create_engine(options.profile, options.model_dir)
    detector = None
    if options.comic_detector:
        path = options.comic_detector.resolve(strict=True)
        detector = text_detector(path)
        name += ' comic-sha256:' + digest(path.read_bytes())
    positions = {page['id']: index for index, page in enumerate(project['pages'])}
    done = failed = 0
    with ChapterSource(project['source']) as source:
        for original in pending:
            if cancelled and cancelled():
                break
            index = positions[original['id']]
            page = dict(original)
            vertical = options.vertical_groups and has_japanese([original])
            if options.redo or options.recheck:
                result = recognize_candidate(page, source, engine, name, detector, vertical_groups=vertical)
            else:
                recognize(page, source, engine, name, detector, vertical_groups=vertical)
                result = page
            pages = list(project['pages'])
            pages[index] = page
            atomic_json(project_path, dict(project, pages=pages))
            project['pages'] = pages
            done += 1
            failed += result['status'] == 'failed'
            if on_progress:
                on_progress(done, total, index + 1, result)
    return dict(done=done, total=total, failed=failed, stopped=done < total)
