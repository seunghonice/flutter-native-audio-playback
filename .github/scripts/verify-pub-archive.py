#!/usr/bin/env python3
"""Check that a pub.dev archive is the exact source represented by this checkout."""

from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tarfile
from pathlib import Path, PurePosixPath


def fail(message: str) -> None:
    raise SystemExit(message)


def main() -> None:
    metadata_path, archive_path, version, repository = sys.argv[1:]
    metadata = json.loads(Path(metadata_path).read_text(encoding="utf-8"))
    if metadata.get("version") != version:
        fail(f"pub.dev returned unexpected version {metadata.get('version')!r}")
    pubspec = metadata.get("pubspec", {})
    if pubspec.get("name") != "native_audio_playback" or pubspec.get("repository") != repository:
        fail("pub.dev package name or repository does not match this source")

    archive_bytes = Path(archive_path).read_bytes()
    actual_sha256 = hashlib.sha256(archive_bytes).hexdigest()
    if actual_sha256 != metadata.get("archive_sha256"):
        fail("pub.dev archive checksum does not match its version metadata")

    tracked = subprocess.run(
        ["git", "ls-files", "-z", "--", "lib", "android", "ios"],
        check=True,
        capture_output=True,
    ).stdout.decode("utf-8").split("\0")
    required = {
        Path("pubspec.yaml"),
        Path("README.md"),
        Path("CHANGELOG.md"),
        Path("LICENSE"),
        *(Path(path) for path in tracked if path),
    }
    present: set[Path] = set()
    seen: set[Path] = set()

    with tarfile.open(archive_path, "r:gz") as archive:
        for member in archive.getmembers():
            if member.isdir():
                continue
            if not member.isfile():
                fail(f"pub.dev archive contains a non-regular member: {member.name}")

            archive_name = PurePosixPath(member.name)
            if archive_name.is_absolute() or ".." in archive_name.parts:
                fail(f"pub.dev archive contains an unsafe path: {member.name}")
            normalized = Path(*(part for part in archive_name.parts if part not in ("", ".")))
            if not normalized.parts or normalized in seen:
                fail(f"pub.dev archive contains an empty or duplicate path: {member.name}")
            seen.add(normalized)

            source_path = normalized
            if not source_path.is_file():
                fail(f"pub.dev archive member is absent from the checkout: {normalized}")
            archived_file = archive.extractfile(member)
            if archived_file is None or archived_file.read() != source_path.read_bytes():
                fail(f"pub.dev archive differs from the checkout: {normalized}")
            present.add(normalized)

    missing = required - present
    if missing:
        fail("pub.dev archive is missing tracked package files: " + ", ".join(sorted(map(str, missing))))


if __name__ == "__main__":
    main()
