"""Run from the repository or copy the tool directory to a Windows desktop."""

import argparse
import json
import os
import re
import sys
import zipfile
from pathlib import Path

from exchange import import_revision, pack, publish
from ocr_jobs import run_ocr
from ppocr import MODEL_HASHES
from project import ChapterSource, apply_edit, atomic_json, create_project, page_at, project_lock, read_json, require
from providers import KEY_ENV, PROVIDERS, checked_timeout, provider_payload, resolve_endpoint
from translation import apply_review, approve, keep_translation, prepare, receive, review_sheet, review_stats
from translation_jobs import pending_requests, request_fields, run_translation, usage_by_model, usage_summary, validate_batches


def arguments():
    parser = argparse.ArgumentParser(description='Local comic OCR and subtitle editor')
    parser.add_argument('project', type=Path, help='local project JSON filename')
    commands = parser.add_subparsers(dest='command', required=True)
    init = commands.add_parser('init')
    init.add_argument('source', type=Path, help='chapter image directory or CBZ')
    init.add_argument('--language', required=True)
    adopt = commands.add_parser('import', help='reopen a published editorial revision as a new project')
    adopt.add_argument('source', type=Path, help='chapter directory or CBZ containing originals')
    adopt.add_argument('--revision', type=Path, help='detached subtitle directory, otherwise use the embedded pair')
    cbz = commands.add_parser('pack', help='flatten a chapter and write a new CBZ')
    cbz.add_argument('destination', type=Path)
    cbz.add_argument('--plain', action='store_true')
    ocr = commands.add_parser('ocr', help='process pending/failed pages, checkpoint each page')
    scope = ocr.add_mutually_exclusive_group()
    scope.add_argument('--page', type=int)
    scope.add_argument('--recheck', action='store_true', help='generate candidates on flagged pages without replacing prior results')
    ocr.add_argument('--redo', action='store_true', help='recognize one edited page into a separate candidate')
    ocr.add_argument('--profile', choices=MODEL_HASHES, help='PP-OCRv6 pair (default: small, medium for --recheck)')
    ocr.add_argument('--model-dir', type=Path, help='directory containing both verified PP-OCRv6 ONNX files')
    grouping = ocr.add_mutually_exclusive_group()
    grouping.add_argument('--vertical-groups', action='store_true', help='group neighboring Japanese vertical columns without extra models')
    grouping.add_argument('--comic-detector', type=Path, help='local RT-DETR ONNX for Japanese manga text grouping')
    show = commands.add_parser('show', help='inspect page and dialogue IDs')
    show.add_argument('page', type=int)
    edit = commands.add_parser('edit', help='apply editorial operations atomically')
    edit.add_argument('page', type=int)
    edit.add_argument('operations', type=Path)
    commands.add_parser('editor', help='open the desktop correction window')
    commands.add_parser('usage', help='summarize saved model batches, elapsed time and reported tokens; not a bill')
    commands.add_parser('review-stats', help='count adopted, edited, unselected and pending candidates by model')
    export = commands.add_parser('export')
    export.add_argument('directory', type=Path, help='new publication directory')
    batch = commands.add_parser('prepare', help='write text-only translation batches for a language')
    batch.add_argument('target')
    batch.add_argument('output', type=Path)
    batch.add_argument('--page', type=int)
    batch.add_argument('--dialogue', action='append', help='restrict to one dialogue ID on --page; repeat for multiple lines')
    batch.add_argument('--glossary', type=Path)
    batch.add_argument('--matching-terms', action='store_true', help='only include terms found in each batch of source lines')
    batch.add_argument('--include-notes', action='store_true', help='include current scene notes of the target lines only')
    batch.add_argument('--batch-size', type=int, default=24, help='maximum dialogues per request, 1 to 24 (default: 24)')
    batch.add_argument('--context', type=int, choices=range(5), default=0,
                       help='include up to N reviewed lines and approved translations before and after each batch')
    mode = batch.add_mutually_exclusive_group()
    mode.add_argument('--redo', action='store_true')
    mode.add_argument('--gaps-only', action='store_true', help='only retry known missing, revised or restructured translations')
    batch.add_argument('--reviewed-only', action='store_true', help='only translate reviewed source dialogues')
    reply = commands.add_parser('receive', help='import one batch reply as review candidates')
    reply.add_argument('reply', type=Path)
    review = commands.add_parser('approve', help='confirm one translation, optionally correcting its text')
    review.add_argument('page', type=int)
    review.add_argument('dialogue')
    review.add_argument('batch')
    decision = review.add_mutually_exclusive_group()
    decision.add_argument('--text')
    decision.add_argument('--keep-previous', action='store_true', help='keep the approved text, close all pending alternatives using the latest batch ID')
    sheet = commands.add_parser('review-sheet', help='write current translation candidates in reading order')
    sheet.add_argument('target')
    sheet.add_argument('output', type=Path)
    sheet.add_argument('--all-candidates', action='store_true', help='include every pending candidate for the current source revision')
    sheet.add_argument('--hints-only', action='store_true', help='only show candidates with local review reminders and their reasons')
    decisions = commands.add_parser('apply-review', help='confirm selected rows after checking the entire review')
    decisions.add_argument('sheet', type=Path)
    remote = commands.add_parser('send', help='preview or send one prepared translation batch')
    remote.add_argument('batch')
    multi = commands.add_parser('send-file', help='preview or resume the batches in a prepare output file')
    multi.add_argument('requests', type=Path)
    for command in (remote, multi):
        command.add_argument('--provider', choices=PROVIDERS, default='openai', help='default: openai (Chat Completions)')
        destination = command.add_mutually_exclusive_group()
        destination.add_argument('--endpoint', help='full POST URL; defaults to the official API for this provider')
        destination.add_argument('--base-url', help='gateway base URL including the API version, e.g. https://host/v1')
        command.add_argument('--model', required=True)
        command.add_argument('--compact', action='store_true', help='use short per-batch dialogue IDs and compact JSON')
        command.add_argument('--timeout', type=int, default=90, help='network operation timeout in seconds (10–900; default: 90)')
        command.add_argument('--allow-endpoint', help='authorize the exact, fully resolved URL shown in the preview')
        auth = command.add_mutually_exclusive_group()
        auth.add_argument('--key-env', help='explicit key variable; custom gateways have no implicit credentials')
        auth.add_argument('--no-key', action='store_true', help='do not read or send a key, e.g. for a trusted gateway')
    args = parser.parse_args()
    if args.command == 'ocr' and args.profile is None:
        args.profile = 'medium' if args.recheck else 'small'
    return args


def send_prepared(project, args):
    url = resolve_endpoint(args.provider, args.model, args.endpoint, base_url=args.base_url)
    checked_timeout(args.timeout)
    single = args.command == 'send'
    if single:
        batch = project.get('batches', {}).get(args.batch)
        require(batch is not None, 'Unknown batch')
        batches = [batch]
    else:
        requests = read_json(args.requests)
        batches = pending_requests(project, requests)
        if len(requests) != len(batches):
            print(f'Skipped {len(requests) - len(batches)} received batches. Use prepare to retry missing items.',
                  file=sys.stderr)
    key_env = args.key_env
    if key_env is None and not args.no_key and url == resolve_endpoint(args.provider, args.model):
        key_env = KEY_ENV[args.provider]
    if key_env is not None:
        require(re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', key_env), 'Expected an environment variable name, not a key')
    if args.allow_endpoint is None:
        validate_batches(project, batches)
        print(len(batches), 'pending batches. Key source:', key_env or 'none', file=sys.stderr)
        for batch in batches:
            payload = provider_payload(batch, args.model, args.provider, compact=args.compact)
            print(url, json.dumps(payload, ensure_ascii=False, indent=2))
        return 0
    require(args.allow_endpoint == url, 'Authorize the exact URL shown in the preview')
    key = os.environ.get(key_env, '') if key_env else ''
    require(not args.key_env or key, 'Selected API key environment variable is empty or missing')

    def progress(done, total, accepted, issues):
        print(f'{done}/{total} batches saved; {accepted} candidates, {issues} issues', file=sys.stderr, flush=True)

    report = run_translation(project, args.project, batches, provider=args.provider, endpoint=url,
                             model=args.model, allowed=url, api_key=key, compact=args.compact, timeout=args.timeout,
                             on_progress=None if single else progress)
    usage = usage_summary(project['batches'][batch['batch']] for batch in batches[:report['done']])
    if single:
        report = dict(accepted=report['accepted'], issues=project['batches'][args.batch]['issues'])
    if usage['reportedBatches']:
        report['usage'] = usage
    print(json.dumps(report))
    return int(bool(report['issues']))


def ocr_progress(done, total, number, result):
    print(f'{done}/{total} page {number}', result['status'], len(result.get('observations', [])), 'boxes',
          len(result.get('dialogues', [])), 'dialogues', result['elapsedMs'], 'ms', flush=True)
    if result['status'] == 'failed':
        print(result['error'], file=sys.stderr)


def run(args):
    with project_lock(args.project):
        if args.command in ('init', 'import'):
            require(not args.project.exists(), 'Project already exists')
            with ChapterSource(args.source) as source:
                project = create_project(source, args.language) if args.command == 'init' else import_revision(source, args.revision)
                atomic_json(args.project, project)
            return 0
        project = read_json(args.project)
        require(project.get('version') == 1, 'Unknown author project version')
        if args.command == 'ocr':
            report = run_ocr(project, args.project, args, on_progress=ocr_progress)
            return int(bool(report['failed']))
        if args.command == 'show':
            print(json.dumps(page_at(project, args.page), ensure_ascii=False, indent=2))
        elif args.command == 'usage':
            print(json.dumps(usage_by_model(project), ensure_ascii=False, indent=2))
        elif args.command == 'review-stats':
            print(json.dumps(review_stats(project), ensure_ascii=False, indent=2))
        elif args.command == 'edit':
            for operation in read_json(args.operations):
                apply_edit(page_at(project, args.page), operation)
            atomic_json(args.project, project)
        elif args.command == 'editor':
            from editor import open_editor
            open_editor(project, args.project)
        elif args.command == 'export':
            publish(project, args.directory)
        elif args.command == 'pack':
            pack(project, args.destination, args.plain)
        elif args.command == 'prepare':
            require(not args.output.exists(), 'Choose a new request file')
            batches = prepare(project, args.target, number=args.page, dialogue_ids=args.dialogue, redo=args.redo, context=args.context,
                              reviewed_only=args.reviewed_only, batch_size=args.batch_size, matching_terms=args.matching_terms,
                              include_notes=args.include_notes, gaps_only=args.gaps_only,
                              glossary=read_json(args.glossary) if args.glossary else None)
            atomic_json(args.project, project)
            atomic_json(args.output, [request_fields(batch) for batch in batches])
            print(len(batches), 'batches')
        elif args.command == 'approve':
            if args.keep_previous:
                keep_translation(project, args.page, args.dialogue, args.batch)
            else:
                approve(project, args.page, args.dialogue, args.batch, args.text)
            atomic_json(args.project, project)
        elif args.command == 'review-sheet':
            require(not args.output.exists(), 'Choose a new review file')
            sheet = review_sheet(project, args.target, all_candidates=args.all_candidates, hints_only=args.hints_only)
            atomic_json(args.output, sheet)
            print(len(sheet['items']), 'pending translations')
        elif args.command == 'apply-review':
            count = apply_review(project, read_json(args.sheet))
            if count:
                atomic_json(args.project, project)
            print(count, 'approved translations')
        elif args.command in ('send', 'send-file'):
            return send_prepared(project, args)
        elif args.command == 'receive':
            report = receive(project, read_json(args.reply))
            atomic_json(args.project, project)
            print(json.dumps(report))
            return int(bool(report['issues']))
    return 0


if __name__ == '__main__':
    try:
        sys.exit(run(arguments()))
    except KeyboardInterrupt:
        sys.exit('Stopped. Previously saved batches and pages are retained.')
    except (ImportError, ValueError, OSError, KeyError, zipfile.BadZipFile) as error:
        sys.exit(str(error))
