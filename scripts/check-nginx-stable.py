#!/usr/bin/env python3
"""Fail the scheduled build when nginx.org publishes a newer stable version."""
from __future__ import annotations

import os
import re
import urllib.request

expected = os.environ["NGINX_VERSION"]
request = urllib.request.Request(
    "https://nginx.org/en/download.html",
    headers={"User-Agent": "mGL-Packages-Nginx-Version-Check/1.0"},
)
with urllib.request.urlopen(request, timeout=30) as response:
    page = response.read().decode("utf-8", errors="replace")

match = re.search(
    r"Stable version(.*?)(?:Legacy versions|Other versions|$)",
    page,
    flags=re.IGNORECASE | re.DOTALL,
)
if not match:
    raise SystemExit("Could not locate the Stable version section on nginx.org.")

versions = re.findall(r"nginx-(\d+\.\d+\.\d+)", match.group(1))
if not versions:
    raise SystemExit("Could not extract the upstream stable Nginx version.")

latest = versions[0]
if latest != expected:
    raise SystemExit(
        f"nginx.org stable is {latest}, but the package pin is {expected}. "
        "Update the source version and SHA-256 after verifying the upstream release."
    )
print(f"Nginx stable pin is current: {expected}")
