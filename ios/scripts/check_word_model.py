#!/usr/bin/env python3
"""Downloads the word model's files exactly as the phone does and checks each SHA-256. Prints the size in all.

usage: check_word_model.py <empty folder>"""
import hashlib, json, os, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
LIST = os.path.join(HERE, "..", "PrivacyMusic", "Resources", "WordModel", "files.json")


def fetch(url):
    for attempt in range(5):
        try:
            with urllib.request.urlopen(url, timeout=120) as answer:
                return answer.read()
        except OSError:
            if attempt == 4:
                raise
            time.sleep(5)


def main():
    out = sys.argv[1]
    total = 0
    with open(LIST, encoding="utf-8") as f:
        files = json.load(f)
    for item in files:
        data = fetch(item["from"] + "/" + item["path"])
        if hashlib.sha256(data).hexdigest() != item["sha256"]:
            sys.exit("::error::word model: wrong SHA-256 for " + item["path"])
        path = os.path.join(out, item["path"])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
        total += len(data)
    print(f"::notice::word model: {len(files)} files, {total} bytes, every SHA-256 matches")


main()
