#!/usr/bin/env python3
"""Create a deterministic opkg Packages index for the mGL Nginx IPK feed."""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import pathlib
import subprocess
import tarfile


def read_control(path: pathlib.Path) -> str:
    raw = subprocess.run(
        ["ar", "p", str(path), "control.tar.gz"],
        check=True,
        stdout=subprocess.PIPE,
    ).stdout
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:*") as archive:
        member = next(
            item for item in archive.getmembers()
            if pathlib.PurePosixPath(item.name).name == "control"
        )
        stream = archive.extractfile(member)
        if stream is None:
            raise RuntimeError(f"Missing control file in {path.name}")
        return stream.read().decode("utf-8").rstrip()


def fields(control: str) -> dict[str, str]:
    result: dict[str, str] = {}
    for line in control.splitlines():
        if line and not line[0].isspace() and ": " in line:
            key, value = line.split(": ", 1)
            result[key] = value
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--directory", required=True, type=pathlib.Path)
    parser.add_argument("--architecture", required=True)
    args = parser.parse_args()

    entries: list[str] = []
    found: set[str] = set()
    for package in sorted(args.directory.glob("*.ipk")):
        control = read_control(package)
        metadata = fields(control)
        name = metadata.get("Package", "")
        arch = metadata.get("Architecture", "")
        if not name or arch != args.architecture:
            raise SystemExit(
                f"Invalid package metadata in {package.name}: "
                f"Package={name!r}, Architecture={arch!r}"
            )
        found.add(name)
        data = package.read_bytes()
        entries.append(
            control
            + f"\nFilename: {package.name}"
            + f"\nSize: {len(data)}"
            + f"\nMD5Sum: {hashlib.md5(data, usedforsecurity=False).hexdigest()}"
            + f"\nSHA256sum: {hashlib.sha256(data).hexdigest()}\n"
        )

    expected = {"nginx-ssl", "nginx-ssl-util"}
    if found != expected:
        raise SystemExit(f"Expected {sorted(expected)}, found {sorted(found)}")

    payload = "\n\n".join(entries) + "\n"
    (args.directory / "Packages").write_text(payload, encoding="utf-8")
    with (args.directory / "Packages.gz").open("wb") as output:
        with gzip.GzipFile(filename="", mode="wb", fileobj=output, compresslevel=9, mtime=0) as stream:
            stream.write(payload.encode("utf-8"))


if __name__ == "__main__":
    main()
