"""Check coordinate bounds and report recognition quality separately from latency."""
import json
import re
import sys
from pathlib import Path

log = Path(sys.argv[1]).read_text(encoding='utf-8')
if 'INSTRUMENTATION_RESULT: probe=completed' not in log:
    sys.exit('Device inference did not complete')
for name, expected in [('0001', '山の下'), ('0002', '入口'), ('0003', '山口日出'), ('long', '山口日出' * 6)]:
    match = re.search(rf'INSTRUMENTATION_RESULT: {name}=(.+)', log)
    page = json.loads(match[1])
    lines = page['lines']
    for row in lines:
        if not (0 <= row['left'] < row['right'] <= page['width'] and
                0 <= row['top'] < row['bottom'] <= page['height'] and 0 <= row['score'] <= 1):
            sys.exit(f'Invalid coordinates or score: {row}')
    text = ''.join(row['text'] for row in lines).replace(' ', '').replace('\n', '')
    print(f"{name}: {page['elapsedMs']} ms, {page['peakPssKb']} KiB PSS, "
          f"{page['tiles']} tile(s), actual={text!r}, expected={expected!r}")
    if not lines or (name == 'long' and (page['tiles'] < 2 or max(r['bottom'] for r in lines) < 4000)):
        sys.exit('Missing text or incorrect long-image mapping')
    if text != expected:
        print(f'::warning::Review recognition of {name}: {text!r} vs {expected!r}')
