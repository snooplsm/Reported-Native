#!/usr/bin/env python3
"""Prepare ONNX Runtime 1.32.0 for iOS without the unavailable upstream SPM host.

Run before xcodegen: python3 scripts/prepare-onnxruntime.py
Optional --nuget supplies an already downloaded official package (still hash-checked).
No third-party binaries, TLS bypasses, or runtime-version substitutions are used.
"""
import argparse
import base64
import hashlib
import io
import json
from pathlib import Path
import plistlib
import time
import urllib.request
import zipfile

VERSION = "1.32.0"
COMMIT = "fab30a46491a40f5e4c968b80e8a59acbbb91b53"
# NuGet's immutable catalog entry for Microsoft's 1.32.0 release:
# https://api.nuget.org/v3/catalog0/data/2026.11.13.10.13.14/microsoft.ml.onnxruntime.1.32.0.json
NUGET_SHA512 = "fj2P9s5o2s5MvwwdDiCF4frwXUJed1gLh1wb0igCUnonbrvfoHMmAFtaj9atgYbBflcQtE3FQ6zGv/s75FQEsQ=="
PACKAGE = Path(__file__).resolve().parents[1] / "Packages" / "OnnxRuntime"
NUGET_URL = f"https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/{VERSION}/microsoft.ml.onnxruntime.{VERSION}.nupkg"


def fetch(url):
    for attempt in range(3):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "Reported-iOS-build"})
            with urllib.request.urlopen(request, timeout=180) as response:
                return response.read()
        except (OSError, TimeoutError):
            if attempt == 2:
                raise
            time.sleep(attempt + 1)


def git_blob_hash(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()


def install_sources():
    for directory in ("objectivec", "objectivec/include"):
        url = f"https://api.github.com/repos/microsoft/onnxruntime/contents/{directory}?ref={COMMIT}"
        for entry in json.loads(fetch(url)):
            if entry["type"] != "file" or not entry["name"].endswith((".h", ".m", ".mm")):
                continue
            target = PACKAGE / entry["path"]
            if target.exists() and git_blob_hash(target.read_bytes()) == entry["sha"]:
                continue
            data = fetch(entry["download_url"])
            if git_blob_hash(data) != entry["sha"]:
                raise ValueError(f"Source integrity check failed: {entry['path']}")
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
    license_data = fetch(f"https://raw.githubusercontent.com/microsoft/onnxruntime/{COMMIT}/LICENSE")
    (PACKAGE / "UPSTREAM-LICENSE").write_bytes(license_data)


def install_binary(nuget):
    cache = PACKAGE / ".cache" / f"onnxruntime-{VERSION}.nupkg"
    if nuget:
        data = Path(nuget).read_bytes()
    elif cache.exists():
        data = cache.read_bytes()
    else:
        print(f"Downloading Microsoft's ONNX Runtime {VERSION} NuGet package", flush=True)
        data = fetch(NUGET_URL)
    if base64.b64encode(hashlib.sha512(data).digest()).decode() != NUGET_SHA512:
        raise ValueError("NuGet SHA-512 mismatch; refusing to install")
    if not nuget and not cache.exists():
        cache.parent.mkdir(parents=True, exist_ok=True)
        cache.write_bytes(data)
    artifacts = PACKAGE / "Artifacts"
    artifacts.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(io.BytesIO(data)) as outer:
        archive = outer.read("runtimes/ios/native/onnxruntime.xcframework.zip")
    with zipfile.ZipFile(io.BytesIO(archive)) as inner:
        for entry in inner.infolist():
            target = (artifacts / entry.filename).resolve()
            if not target.is_relative_to(artifacts.resolve()):
                raise ValueError("Unsafe framework archive path")
        inner.extractall(artifacts)
    framework = artifacts / "onnxruntime.xcframework"
    info = plistlib.loads((framework / "Info.plist").read_bytes())
    libraries = info["AvailableLibraries"]
    if not any(lib.get("SupportedPlatform") == "ios" and lib.get("SupportedPlatformVariant") == "simulator"
               and "arm64" in lib["SupportedArchitectures"] for lib in libraries):
        raise ValueError("Missing arm64 simulator slice")
    if not any(lib.get("SupportedPlatform") == "ios" and not lib.get("SupportedPlatformVariant")
               and "arm64" in lib["SupportedArchitectures"] for lib in libraries):
        raise ValueError("Missing iOS device slice")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nuget", help="Local Microsoft.ML.OnnxRuntime 1.32.0 .nupkg")
    args = parser.parse_args()
    install_binary(args.nuget)
    install_sources()
    print(f"ONNX Runtime {VERSION} ready: verified binary + sources at {COMMIT}")


if __name__ == "__main__":
    main()
