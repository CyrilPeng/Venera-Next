"""Group and review Japanese manga OCR proposals."""

import re
import unicodedata
from bisect import bisect_left
from itertools import pairwise
from statistics import median

from PIL import Image


_HAN = re.compile('[一-鿿]')
_KANA = re.compile('[ぁ-ゖァ-ヺ][ぁ-ゖァ-ヺー]+')
_NUMERALS = '〇零一二三四五六七八九十百千万萬亿億兆'
_NUMBER = re.compile(rf'\d|[{_NUMERALS}]\s*[円元%％]')
_QUANTITY = re.compile(
    r'(?:[¥$€£]\s*)?[+-]?\d+(?:\.\d+)?(?:\s*[百千万亿兆]){0,3}'
    r'(?:\s*(?:円|元|%|歳|年|月|日|時間|時|分|秒|人|回|個|枚|件|度|°C'
    r'|(?:kg|mg|g|mm|cm|km|mL|ml|L|l|m)(?![a-zA-Z])))?'
    rf'|[{_NUMERALS}]{{1,16}}\s*[円元%]'
)
_UNIT_VARIANTS = str.maketrans('萬億歲岁−', '万亿歳歳-')


def possible_ruby(lines):
    if len(lines) < 2:
        return False
    widths = [max(point[0] for point in line['quad']) - min(point[0] for point in line['quad']) for line in lines]
    main_width = max((width for line, width in zip(lines, widths) if _HAN.search(line['text'])), default=0)
    return any(width < main_width * .7 and _KANA.fullmatch(line['text'])
               for line, width in zip(lines, widths))


def _bounds(line):
    horizontal, vertical = zip(*line['quad'])
    return min(horizontal), min(vertical), max(horizontal), max(vertical)


def _ruby_host(guide, bodies):
    left, top, right, bottom = _bounds(guide)
    width = right - left
    if not 0 < width < bottom - top:
        return None
    min_edge = left - width / 2
    pitch = (bottom - top) / len(guide['text'])
    host = None
    for body, (main_left, main_top, main_right, main_bottom) in bodies:
        if not (min_edge <= main_right < right and main_top <= top < bottom <= main_bottom and
                width < (main_right - main_left) * .7 and left > (main_left + main_right) / 2):
            continue
        main_pitch = (main_bottom - main_top) / len(body['text'])
        center = ((top + bottom) / 2 - main_top) / main_pitch
        if pitch >= main_pitch * .7 or not _HAN.match(body['text'], int(center)):
            continue
        if host is not None:
            return None
        host = body
    return host


def ruby_suggestion(page, item):
    if (page.get('sourceLanguage', '').split('-')[0].lower() not in ('ja', 'jpn', 'jp', 'japan') or
            item['reviewed'] or item['revision'] != 1 or item['direction'] != 'vertical-rl'):
        return None
    refs = item['observations']
    if len(refs) < 2 or len(set(refs)) != len(refs):
        return None
    raw = {line['id']: line for line in page['observations']}
    if any(key not in raw for key in refs):
        return None
    lines = [raw[key] for key in refs]
    if ''.join(line['text'] for line in lines) != item['text']:
        return None
    bodies = [(line, _bounds(line)) for line in lines
              if line['direction'] == 'vertical-rl' and _HAN.search(line['text'])]
    omitted = set()
    for index, (guide, host) in enumerate(pairwise(lines)):
        if guide['direction'] != 'vertical-rl' or not _KANA.fullmatch(guide['text']):
            continue
        if _ruby_host(guide, bodies) is host:
            omitted.add(index)
    if not omitted:
        return None
    return ''.join(line['text'] for index, line in enumerate(lines) if index not in omitted)


def _quantities(content):
    normalized = unicodedata.normalize('NFKC', content).translate(_UNIT_VARIANTS)
    normalized = re.sub(r'(?<=\d)(?:\s*,\s*| +)(?=\d{3}(?!\d))', '', normalized)
    return [re.sub(r'\s+', '', value) for value in _QUANTITY.findall(normalized)]


def _number_flags(dialogues, candidates):
    flags = {index: '数字' for index, item in enumerate(dialogues) if not item['reviewed'] and _NUMBER.search(item['text'])}
    if not candidates or all(item['reviewed'] for item in dialogues):
        return flags
    numbered = [item for item in candidates if _NUMBER.search(item['text'])]
    if not flags and not numbered:
        return flags
    find_original = _region_search(dialogues)
    find_candidate = _region_search(candidates)
    positions = set(flags).union(find_original(candidate) for candidate in numbered)
    for index in positions:
        if index is None or dialogues[index]['reviewed']:
            continue
        item = dialogues[index]
        match = find_candidate(item)
        if match is None:
            continue
        candidate = candidates[match]
        if _quantities(item['text']) != _quantities(candidate['text']) and find_original(candidate) == index:
            flags[index] = '复识数字或单位不一致'
    return flags


def review_flags(page):
    raw = {line['id']: line for line in page['observations']}
    numbers = _number_flags(page['dialogues'], page.get('ocrCandidate', {}).get('dialogues', []))
    flagged = {}
    for index, item in enumerate(page['dialogues']):
        if item['reviewed']:
            continue
        lines = [raw[key] for key in item['observations']]
        reasons = []
        if index in numbers:
            reasons.append(numbers[index])
        if any(line['confidence'] < .85 for line in lines):
            reasons.append('低置信度')
        if item['direction'] == 'vertical-rl' and possible_ruby(lines):
            reasons.append('疑似注音')
        if reasons:
            flagged[index] = reasons
    return flagged


def text_detector(model):
    import numpy as np
    import onnxruntime as ort

    options = ort.SessionOptions()
    options.intra_op_num_threads = 2
    options.inter_op_num_threads = 1
    session = ort.InferenceSession(str(model), options, providers=['CPUExecutionProvider'])

    def detect(image):
        with image.resize((640, 640), Image.Resampling.BILINEAR) as resized:
            pixels = np.asarray(resized, dtype=np.float32).transpose(2, 0, 1) / 255
        labels, boxes, scores = session.run(['labels', 'boxes', 'scores'], {
            'images': pixels[None], 'orig_target_sizes': np.asarray([image.size], dtype=np.int64),
        })
        return [box.tolist() for label, box, score in zip(labels[0], boxes[0], scores[0], strict=True)
                if label in (1, 2) and score >= 0.5 and np.isfinite(box).all()]

    return detect


def coverage(inner, outer):
    left, top, right, bottom = inner
    width = max(0, min(right, outer[2]) - max(left, outer[0]))
    height = max(0, min(bottom, outer[3]) - max(top, outer[1]))
    return width * height / ((right - left) * (bottom - top))


def _unique_match(area, indexed_candidates):
    match = None
    for index, candidate in indexed_candidates:
        other = candidate['area']
        if coverage(other, area) < .6 or coverage(area, other) < .6:
            continue
        if match is not None:
            return None
        match = index
    return match


def matching_candidate(item, candidates):
    return _unique_match(item['area'], enumerate(candidates))


def _region_search(candidates):
    centers = [sorted((item['area'][axis] + item['area'][axis + 2], index)
                      for index, item in enumerate(candidates)) for axis in (0, 1)]

    def find(item):
        area = item['area']
        windows = []
        for axis, points in enumerate(centers):
            first = bisect_left(points, (2 * area[axis],))
            stop = bisect_left(points, (2 * area[axis + 2],))
            windows.append((stop - first, axis, first))
        count, axis, first = min(windows)
        nearby = centers[axis][first:first + count]
        return _unique_match(area, ((index, candidates[index]) for center, index in nearby))

    return find


def reading_order(items, *, vertical, tolerance):
    axis = 0 if vertical else 1
    sign = -1 if vertical else 1

    def primary(item):
        return sign * item['area'][axis]

    ordered = sorted(items, key=primary)
    start = 0
    while start < len(ordered):
        end = start + 1
        while end < len(ordered) and primary(ordered[end]) - primary(ordered[start]) <= tolerance:
            end += 1
        yield from sorted(ordered[start:end], key=lambda item: item['area'][1 - axis], reverse=not vertical)
        start = end


def _aligned_columns(right, left):
    right_width = right[2] - right[0]
    left_width = left[2] - left[0]
    width = (right_width + left_width) / 2
    gap = right[0] - left[2]
    overlap = min(right[3], left[3]) - max(right[1], left[1])
    return (min(right_width, left_width) >= .7 * max(right_width, left_width) and
            -.4 * width <= gap <= .5 * width and abs(right[1] - left[1]) <= .5 * width and
            overlap >= .8 * min(right[3] - right[1], left[3] - left[1]))


def _column_links(lines, centers, budget):
    eligible = set()
    horizontal = [item['area'] for item in lines if item['direction'] == 'horizontal-tb']
    for index, item in enumerate(lines):
        left, top, right, bottom = item['area']
        if (item['direction'] == 'vertical-rl' and not item['reviewed'] and item['revision'] == 1 and
                len(item['observations']) == 1 and not item.get('translations') and bottom - top >= 1.5 * (right - left)):
            eligible.add(index)
    following, preceding = {}, {}
    for center, index in centers:
        if index not in eligible:
            continue
        right = lines[index]['area']
        start = bisect_left(centers, (center - 2 * (right[2] - right[0]),))
        stop = bisect_left(centers, (center,))
        budget -= stop - start
        if budget < 0:
            return {}
        for other_center, other in centers[start:stop]:
            left = lines[other]['area']
            if other not in eligible or not _aligned_columns(right, left):
                continue
            between = bisect_left(centers, (other_center, len(lines)))
            budget -= stop - between + len(horizontal)
            if budget < 0:
                return {}
            top, bottom = max(left[1], right[1]), min(left[3], right[3])
            if any(lines[pos]['area'][1] < bottom and lines[pos]['area'][3] > top
                   for _, pos in centers[between:stop]):
                continue
            if any(box[0] < center and box[2] > other_center and box[1] < bottom and box[3] > top
                   for box in horizontal):
                continue
            following[index] = other if index not in following else None
            preceding[other] = index if other not in preceding else None
    return {index: other for index, other in following.items() if preceding.get(other) == index}


def group_vertical_dialogues(lines):
    """Join unambiguous right-to-left OCR columns in place of their earliest draft."""
    centers = sorted(((item['area'][0] + item['area'][2]) / 2, index) for index, item in enumerate(lines))
    budget = max(8192, 128 * len(lines))
    links = _column_links(lines, centers, budget)
    starts = links.keys() - set(links.values())
    result = list(lines)
    for first in starts:
        chain = [first]
        while chain[-1] in links:
            chain.append(links[chain[-1]])
        members = [lines[index] for index in chain]
        if sum(len(item['text']) for item in members) > 32768:
            continue
        left, top, right, bottom = zip(*(item['area'] for item in members))
        area = [min(left), min(top), max(right), max(bottom)]
        start = bisect_left(centers, (area[0],))
        stop = bisect_left(centers, (area[2],))
        budget -= stop - start
        if budget < 0:
            return list(lines)
        selected = set(chain)
        if any(index not in selected and coverage(lines[index]['area'], area) > .5
               for _, index in centers[start:stop]):
            continue
        for index in chain:
            result[index] = None
        result[min(chain)] = {**members[0], 'area': area, 'text': ''.join(item['text'] for item in members),
                              'observations': [item['observations'][0] for item in members]}
    return [item for item in result if item is not None]


def group_dialogues(lines, regions):
    groups = {}
    for line in lines:
        matches = [index for index, box in enumerate(regions) if coverage(line['area'], box) >= 0.6]
        key = matches[0] if len(matches) == 1 else line['id']
        groups.setdefault(key, []).append(line)
    proposals = []
    for key, members in groups.items():
        if not isinstance(key, int):
            proposals.extend(members)
            continue
        left, top, right, bottom = zip(*(item['area'] for item in members))
        vertical = sum(bottom) - sum(top) > sum(right) - sum(left)
        if vertical:
            width = median(end - start for start, end in zip(left, right))
            members = list(reading_order(members, vertical=True, tolerance=width / 2))
        else:
            members.sort(key=lambda item: (item['area'][1], item['area'][0]))
        box = regions[key]
        area = [min(min(left), box[0]), min(min(top), box[1]), max(max(right), box[2]), max(max(bottom), box[3])]
        proposals.append({**members[0], 'text': ''.join(item['text'] for item in members), 'area': area,
                          'observations': [ref for item in members for ref in item['observations']],
                          'direction': 'vertical-rl' if vertical else 'horizontal-tb'})
    if not proposals:
        return []
    height = median(item['area'][3] - item['area'][1] for item in proposals)
    return list(reading_order(proposals, vertical=False, tolerance=height / 2))
