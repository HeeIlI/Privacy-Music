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


def others(text):
    """What the other threads that run the app's own code were at: (count, the app's innermost line)."""
    found, count, best = [], 0, None
    for line in text.splitlines():
        match = LINE.match(line)
        if re.search(r"\bThread_\d+", line):
            if best:
                found.append(best)
            best, count = None, int(match["count"]) if match else 0
            main = "com.apple.main-thread" in line
        elif line.startswith("Total number in stack"):
            break
        elif match and "(in PrivacyMusic" in match["what"] and not main and "main (in" not in match["what"]:
            if int(match["count"]) * 2 > count:
                best = (int(match["count"]), match["what"])
    if best:
        found.append(best)
    return sorted(found, reverse=True)[:3]


def main(folder):
    files = sorted(pathlib.Path(folder).glob("sample-*.txt"))
    busy = 0
    for file in files:
        text = file.read_text(errors="replace")
        path = busiest(main_thread(text))
        # One line for every sample, also of a resting main thread: a query that hangs then says "not the app".
        load = re.search(r"^Load Address.*|^Physical footprint:.*", text, re.M)
        print(f"SAMPLE {file.name} {path[0][0] if path else 0}x ends in {path[-1][1][:90] if path else '-'} | "
              f"{load.group(0) if load else ''} | " + "; ".join(f"{n}x {w[:110]}" for n, w in others(text)))
        beside = file.with_name(file.name.replace("sample-", "load-"))
        if beside.exists():
            lines = beside.read_text(errors="replace").splitlines()
            print("SAMPLE   load " + " | ".join(re.sub(r"\s+", " ", l).strip().replace("/Applications/", "")[-90:] for l in lines))
        # Resting means waiting in the run loop itself. A main thread that waits for an answer of another process ends
        # in mach_msg too, and that is what makes a page not answer.
        if not path or any("__CFRunLoopServiceMachPort" in what for _, what in path[-6:]):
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
