#!/usr/bin/env python3
"""Prints what the app's main thread was busy with in the `sample` files of a UI run: a page that does not answer is
then explained in the job's log itself. Samples of a resting main thread are only counted."""
import pathlib
import re
import sys

LINE = re.compile(r"^(?P<lead>[\s+!:|]*)(?P<count>\d+) (?P<what>.+)$")


def main_thread(text):
    """(count, depth, what) of the main thread's call tree."""
    rows, inside = [], False
    for line in text.splitlines():
        match = LINE.match(line)
        if "com.apple.main-thread" in line:
            inside = True
        elif inside and (not match or re.search(r"\bThread_\d+", line)):
            break
        if inside and match:
            rows.append((int(match["count"]), len(match["lead"]), match["what"]))
    return rows


def busiest(rows):
    """The heaviest path from the top of the tree to its end."""
    path, index = [], 0
    while index < len(rows):
        count, depth, what = rows[index]
        path.append((count, what))
        end = index + 1
        children = []
        while end < len(rows) and rows[end][1] > depth:
            children.append(end)
            end += 1
        if not children:
            break
        level = min(rows[i][1] for i in children)
        index = max((i for i in children if rows[i][1] == level), key=lambda i: rows[i][0])
    return path


def main(folder):
    files = sorted(pathlib.Path(folder).glob("sample-*.txt"))
    busy = 0
    for file in files:
        path = busiest(main_thread(file.read_text(errors="replace")))
        if not path or "mach_msg" in path[-1][1] or "mach_msg" in path[-2 if len(path) > 1 else -1][1]:
            continue
        busy += 1
        if busy > 40:
            continue
        print(f"SAMPLE {file.name} main thread, {path[0][0]} samples")
        for count, what in path[-45:]:
            print(f"SAMPLE   {count} {re.sub(r'  +', ' ', what)[:190]}")
    print(f"SAMPLE files={len(files)} busy={busy}")


if __name__ == "__main__":
    main(sys.argv[1])
