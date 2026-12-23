#!/usr/bin/env python3
"""Fails when a song length is read or written outside the one source of truth (FIX-ios-072-song-lengths).

Rules (paths relative to ios/):
  L1  AVFoundation lengths (item/asset .duration.seconds, load(.duration), load(.timeRange), .timeRange.end)
      only in Player/MediaLength.swift and Player/QuietTail.swift. Buffer ranges (timeRangeValue.duration) are fine.
  L2  The old stores (SavedLengths, LengthStore, StatsMigration.fixed) only in Music/SongLength.swift and
      Music/LengthMigration.swift.
  L3  Song/Track `.duration` (read or write) only in the files that parse YouTube, define the models, or are the
      length module. Everything else asks LengthBook. The player's own `player.duration`/`self.duration`
      (PlayerController's shown length) is allowed to be read.
  L4  In Player/PlayerController.swift the shown length `duration` is assigned only on lines marked
      `// length-apply` (inside applyLength()).
  A line may opt out with a trailing comment `// length-ok: <reason>`; the reason must not be empty.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = [ROOT / d for d in ("PrivacyMusic", "Shared", "PrivacyMusicWidgets")]

L1_ALLOWED = {"PrivacyMusic/Player/MediaLength.swift", "PrivacyMusic/Player/QuietTail.swift"}
L2_ALLOWED = {"PrivacyMusic/Music/SongLength.swift", "PrivacyMusic/Music/LengthMigration.swift"}
L3_ALLOWED = L1_ALLOWED | L2_ALLOWED | {
    "PrivacyMusic/Music/YTParser.swift", "PrivacyMusic/Music/Models.swift", "PrivacyMusic/Library/Track.swift",
    "PrivacyMusic/Music/PlaylistShare.swift", "PrivacyMusic/Backup/BackupImport.swift",
    "PrivacyMusic/Library/MetadataReader.swift", "PrivacyMusic/App/UITestSeed.swift",
    "Shared/PlayerActivity.swift", "PrivacyMusicWidgets/PlayerLiveActivity.swift",
    "PrivacyMusic/Library/LibraryStore.swift", "PrivacyMusic/Player/LiveActivity.swift",
}
L4_FILE = "PrivacyMusic/Player/PlayerController.swift"
L4 = re.compile(r"(?<![\w.])(?:self\.)?duration\s*=(?!=)")

L1 = re.compile(r"(?<!timeRangeValue)\.duration\.seconds|load\(\.duration\)|load\(\.timeRange\)|\.timeRange\.end")
L2 = re.compile(r"\bSavedLengths\b|\bLengthStore\b|StatsMigration\.fixed")
# `.duration` that is not the player's own shown length and not an animation/argument label.
L3 = re.compile(r"(?<![\w.])(?!player\.|self\.|p\.)([A-Za-z_$][\w$]*(?:\??\.[A-Za-z_]\w*)*)\??\.duration\b(?!\s*:)")
OPT_OUT = re.compile(r"//\s*length-ok:\s*\S")

def strip_comments(line: str) -> str:
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', line.split("//", 1)[0])

def main() -> int:
    problems = []
    for base in SOURCES:
        for path in sorted(base.rglob("*.swift")):
            rel = path.relative_to(ROOT).as_posix()
            for n, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if OPT_OUT.search(raw):
                    continue
                code = strip_comments(raw)
                if rel not in L1_ALLOWED and L1.search(code):
                    problems.append(f"{rel}:{n}: L1 AVFoundation length outside MediaLength: {raw.strip()}")
                if rel not in L2_ALLOWED and L2.search(code):
                    problems.append(f"{rel}:{n}: L2 old length store: {raw.strip()}")
                if rel == L4_FILE and L4.search(code) and "// length-apply" not in raw:
                    problems.append(f"{rel}:{n}: L4 duration written outside applyLength(): {raw.strip()}")
                if rel not in L3_ALLOWED:
                    for m in L3.finditer(code):
                        owner = m.group(1)
                        if owner.split(".")[0] in {"player", "self", "p", "clock"} or owner.endswith("timeRangeValue"):
                            continue
                        problems.append(f"{rel}:{n}: L3 song length read past LengthBook: {raw.strip()}")
                        break
    for p in problems:
        print(p)
    print(f"check_lengths: {len(problems)} problem(s)")
    return 1 if problems else 0

if __name__ == "__main__":
    sys.exit(main())
