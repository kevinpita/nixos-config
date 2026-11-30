import json
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from difflib import SequenceMatcher


def read_clipboard(wl_paste, primary):
    command = [wl_paste, "--no-newline", "--type", "text"]
    if primary:
        command.append("--primary")
    try:
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=2)
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    return result.stdout.decode("utf-8", errors="replace")


def utf16_length(text):
    return len(text.encode("utf-16-le")) // 2


def offsets(parts, separator_width):
    starts = [0]
    for part in parts:
        starts.append(starts[-1] + utf16_length(part) + separator_width)
    return starts


def word_changes(left, right):
    words = [re.findall(r"\w+|[^\w\s]|\s+", line) for line in (left, right)]
    starts = [offsets(tokens, 0) for tokens in words]
    for tag, l0, l1, r0, r1 in SequenceMatcher(None, *words).get_opcodes():
        if tag != "equal":
            for side, start, end in ((0, l0, l1), (1, r0, r1)):
                if start != end:
                    yield side, starts[side][start], starts[side][end]


def compare(left, right):
    lines = [text.split("\n") if text else [] for text in (left, right)]
    starts = [offsets(side, 1) for side in lines]
    ranges = [[], []]
    counts = [0, 0]
    for tag, l0, l1, r0, r1 in SequenceMatcher(None, *lines).get_opcodes():
        if tag == "equal":
            continue
        for side, start, end in ((0, l0, l1), (1, r0, r1)):
            counts[side] += end - start
            if start != end:
                ranges[side].append([starts[side][start], starts[side][end] - 1, False])
        if tag == "replace":
            for l, r in zip(range(l0, l1), range(r0, r1)):
                # Long single lines still receive line highlights.
                if len(lines[0][l]) + len(lines[1][r]) > 4096:
                    continue
                for side, start, end in word_changes(lines[0][l], lines[1][r]):
                    base = starts[side][(l, r)[side]]
                    ranges[side].append([base + start, base + end, True])
    return {"left": ranges[0], "right": ranges[1], "removed": counts[0], "added": counts[1]}


if sys.argv[1] == "capture":
    wl_paste = sys.argv[2]
    with ThreadPoolExecutor(max_workers=2) as pool:
        clipboard = pool.submit(read_clipboard, wl_paste, False)
        selection = pool.submit(read_clipboard, wl_paste, True)
        print(json.dumps([clipboard.result(), selection.result()]))
else:
    print(json.dumps(compare(*json.loads(sys.stdin.buffer.readline()))))
