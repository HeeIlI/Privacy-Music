#!/usr/bin/env python3
"""The length checker must fail on a forbidden read and pass on an opt-out (run in CI next to check_lengths.py)."""
import pathlib, shutil, subprocess, sys, tempfile

here = pathlib.Path(__file__).resolve().parent
with tempfile.TemporaryDirectory() as tmp:
    root = pathlib.Path(tmp)
    (root / "scripts").mkdir()
    shutil.copy(here / "check_lengths.py", root / "scripts" / "check_lengths.py")
    ui = root / "PrivacyMusic" / "UI"
    ui.mkdir(parents=True)
    (root / "Shared").mkdir(); (root / "PrivacyMusicWidgets").mkdir()
    def run():
        return subprocess.run([sys.executable, "-I", str(root / "scripts" / "check_lengths.py")], capture_output=True, text=True)
    (ui / "Row.swift").write_text("let x = song.duration\n")
    bad = run()
    (ui / "Row.swift").write_text("let x = song.duration // length-ok: test\nlet y = player.duration\n")
    good = run()
    (ui / "Row.swift").write_text("let x = item.duration.seconds // \n")
    avf = run()
    ok = bad.returncode == 1 and good.returncode == 0 and avf.returncode == 1
    print("test_check_lengths:", "ok" if ok else f"FAILED bad={bad.returncode} good={good.returncode} avf={avf.returncode}")
    sys.exit(0 if ok else 1)
