#!/usr/bin/env python3
"""Turns off the video Xcode records of every UI test, in an .xctestrun file: its software encoder took a whole core of
the runner. Screenshots taken by the tests themselves are kept."""
import plistlib
import sys


def targets(run):
    for configuration in run.get("TestConfigurations", []):
        yield from configuration.get("TestTargets", [])
    for value in run.values():
        if isinstance(value, dict) and "TestBundlePath" in value:
            yield value


with open(sys.argv[1], "rb") as file:
    run = plistlib.load(file)
count = 0
for target in targets(run):
    target["PreferredScreenCaptureFormat"] = "screenshots"
    target["SystemAttachmentLifetime"] = "keepNever"
    count += 1
with open(sys.argv[1], "wb") as file:
    plistlib.dump(run, file)
print(f"{count} test targets without video")
sys.exit(0 if count else 1)
