#!/usr/bin/env python3
import io
import pathlib
import subprocess
import sys
import tarfile

if len(sys.argv) != 2:
    raise SystemExit("usage: validate-openwrt-ipk.py DIRECTORY")

directory = pathlib.Path(sys.argv[1])
expected = {"nginx-ssl", "nginx-ssl-util"}
found = set()
packages = sorted(directory.glob("*.ipk"))

for package in packages:
    control_tar = subprocess.run(
        ["ar", "p", str(package), "control.tar.gz"],
        check=True,
        capture_output=True,
    ).stdout
    with tarfile.open(fileobj=io.BytesIO(control_tar), mode="r:*") as archive:
        member = next(
            m for m in archive.getmembers()
            if pathlib.PurePosixPath(m.name).name == "control"
        )
        stream = archive.extractfile(member)
        if stream is None:
            raise SystemExit(f"Missing control metadata in {package.name}")
        fields = {}
        for line in stream.read().decode().splitlines():
            if ": " in line:
                key, value = line.split(": ", 1)
                fields[key] = value

    found.add(fields.get("Package", ""))
    if fields.get("Architecture") != "aarch64_cortex-a53":
        raise SystemExit(
            f"Unexpected IPK architecture in {package.name}: "
            f"{fields.get('Architecture')}"
        )

if found != expected or len(packages) != len(expected):
    raise SystemExit(f"Unexpected IPK package set: {sorted(found)}")

print("Validated nginx-ssl and nginx-ssl-util IPK control metadata.")
