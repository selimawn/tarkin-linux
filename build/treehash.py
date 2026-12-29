#!/usr/bin/env python3
"""Stable SHA-256 of regular-file contents (sorted paths) for a tar or a tree.

Used to pin the chromiumos kernel a173 snapshot: googlesource +archive
gzip wrappers are not bit-identical across downloads, but file contents are.
"""
from __future__ import annotations

import hashlib
import os
import sys
import tarfile


def _combine(items: list[tuple[str, str]]) -> tuple[str, int]:
    items = sorted(items)
    lines = "\n".join(f"{h}  {n}" for n, h in items) + "\n"
    return hashlib.sha256(lines.encode()).hexdigest(), len(items)


def from_tar(path: str) -> tuple[str, int]:
    items: list[tuple[str, str]] = []
    with tarfile.open(path, "r:*") as tar:
        for member in tar.getmembers():
            if not member.isfile():
                continue
            data = tar.extractfile(member).read()
            name = "./" + member.name.lstrip("./")
            items.append((name, hashlib.sha256(data).hexdigest()))
    return _combine(items)


def from_tree(root: str) -> tuple[str, int]:
    items: list[tuple[str, str]] = []
    for dirpath, _dirnames, filenames in os.walk(root, followlinks=False):
        for filename in filenames:
            path = os.path.join(dirpath, filename)
            if os.path.islink(path) or not os.path.isfile(path):
                continue
            rel = "./" + os.path.relpath(path, root).replace(os.sep, "/")
            with open(path, "rb") as fh:
                items.append((rel, hashlib.sha256(fh.read()).hexdigest()))
    return _combine(items)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <tar-or-directory>", file=sys.stderr)
        return 2
    path = sys.argv[1]
    digest, count = from_tree(path) if os.path.isdir(path) else from_tar(path)
    print(f"{digest}  {count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
