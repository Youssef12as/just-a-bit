#!/usr/bin/env python3
"""Check that a commit holds exactly the sources a package was built from.

    python scripts/release/verify_source.py RELEASE.json [REV]

RELEASE.json (inside a package, or extracted from a ZIP) lists in
source.files the SHA-256 of every production file read when the package was
made (LF line endings, as Git stores them). For each one, the blob at REV
(default HEAD) must have the same SHA-256. A package made from the working
tree (source.kind = worktree) is thereby tied to the commit that later
records that tree. Exit code 0 only if every file matches.
"""
from __future__ import annotations

import hashlib
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    if len(sys.argv) not in (2, 3):
        print(__doc__)
        return 2
    release = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    rev = sys.argv[2] if len(sys.argv) == 3 else "HEAD"
    commit = subprocess.run(["git", "rev-parse", rev], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    files = release.get("source", {}).get("files", {})
    if not files:
        print("RELEASE.json has no source.files list")
        return 1
    bad = []
    for path, want in sorted(files.items()):
        proc = subprocess.run(["git", "show", f"{commit}:{path}"], cwd=ROOT, capture_output=True)
        got = hashlib.sha256(proc.stdout).hexdigest() if proc.returncode == 0 else "missing"
        if got != want:
            bad.append(f"{path}: package {want[:12]}, {rev} {got[:12]}")
    print(f"{release.get('package')} built from {release.get('source_revision')}")
    print(f"checked {len(files)} source files against {commit}")
    for line in bad:
        print(f"  DIFFERENT {line}")
    print("RESULT " + ("MATCH" if not bad else "MISMATCH"))
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())
