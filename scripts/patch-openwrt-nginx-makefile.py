#!/usr/bin/env python3
import pathlib
import re
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: patch-openwrt-nginx-makefile.py PATH")

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

text, module_count = re.subn(
    r"(?ms)^# 3rd-party modules\n.*?^PKG_MOD_PATCHED :=[^\n]*\n",
    "PKG_MOD_EXTRA :=\nPKG_MOD_ALL :=\nPKG_MOD_PATCHED :=\n",
    text,
    count=1,
)
if module_count != 1:
    raise SystemExit("Could not isolate optional Nginx module declarations.")

text, version_count = re.subn(
    r"(?m)^PKG_VERSION:=.*$",
    "PKG_VERSION:=1.30.9",
    text,
    count=1,
)
text, hash_count = re.subn(
    r"(?m)^PKG_HASH:=.*$",
    "PKG_HASH:=ac9d2bdee6da1f98e12eedf25775048dab2ca2253a4979f54f0402eaaf414039",
    text,
    count=1,
)
if version_count != 1 or hash_count != 1:
    raise SystemExit("Could not safely pin Nginx source version and SHA-256.")

lines = text.splitlines()
targets = [
    i for i, line in enumerate(lines)
    if line.lstrip().startswith("$(eval") and "BuildPackage,nginx-ssl" in line
]
if len(targets) != 1:
    print("BuildPackage declarations found:")
    print("\n".join(line for line in lines if "BuildPackage" in line))
    raise SystemExit(
        f"Expected one official nginx-ssl package target, found {len(targets)}."
    )

text = "\n".join(lines[: targets[0] + 1]) + "\n"
path.write_text(text, encoding="utf-8")
print("Prepared the official Nginx SSL recipe with optional modules disabled.")
