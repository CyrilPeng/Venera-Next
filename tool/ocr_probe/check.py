"""Measure public sample recall separately from spurious detections and latency."""
import json
import re
import sys
from pathlib import Path


def compact(text):
    return ''.join(text.split())


def in_area(row, area, offset):
    x = (row['left'] + row['right']) / 2
    y = (row['top'] + row['bottom']) / 2 - offset
    return area[0] <= x <= area[2] and area[1] <= y <= area[3]


log = Path(sys.argv[1]).read_text(encoding='utf-8')
if 'INSTRUMENTATION_RESULT: probe=completed' not in log:
    sys.exit('Device inference did not complete')
fixtures = Path('spec/comic-subtitles/fixtures/dialogues.json')
pages = json.loads(fixtures.read_text(encoding='utf-8'))['pages']
failures = []
for name, sample, copies in [('0001', pages[0], 1), ('0002', pages[1], 1),
                             ('0003', pages[2], 1), ('long', pages[2], 6)]:
    match = re.search(rf'INSTRUMENTATION_RESULT: {name}=(.+)', log)
    page = json.loads(match[1])
    width, height = sample['size']
    if (page['width'], page['height']) != (width, height * copies) or (copies > 1 and page['tiles'] < 2):
        sys.exit(f'Invalid dimensions or tiling: {name}')
    lines = page['lines']
    for row in lines:
        if not (0 <= row['left'] < row['right'] <= page['width'] and
                0 <= row['top'] < row['bottom'] <= page['height'] and 0 <= row['score'] <= 1):
            sys.exit(f'Invalid coordinates or score: {row}')
    matched = set()
    for n in range(copies):
        for dialogue in sample['dialogues']:
            expected = dialogue['texts'][sample['sourceLanguage']]
            indices = [i for i, row in enumerate(lines) if in_area(row, dialogue['area'], n * height)]
            actual = compact(''.join(lines[i]['text'] for i in indices))
            if actual != expected:
                failures.append(f"{name}/{n}/{dialogue['id']}: {actual!r} vs {expected!r}")
            matched.update(indices)
    extra = [row['text'] for i, row in enumerate(lines) if i not in matched]
    print(f"{name}: {page['elapsedMs']} ms, {page['peakPssKb']} KiB PSS, "
          f"{page['tiles']} tile(s), {len(lines)} regions, extras={extra!r}")
    if extra:
        print(f'::warning::Review spurious detections on {name}: {extra!r}')
if failures:
    sys.exit('\n'.join(failures))
