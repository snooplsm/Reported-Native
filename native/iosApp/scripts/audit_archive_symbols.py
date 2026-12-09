#!/usr/bin/env python3
"""Find real matching dSYMs; distinguish unlinked Xcode framework placeholders.

Never synthesizes empty symbols or substitutes a dSYM from another build.
Only run --copy against a newly created archive, before distribution/signing.
"""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess


def command(*args):
    result = subprocess.run(args, capture_output=True, text=True)
    return result.stdout if result.returncode == 0 else ""


def parse_uuids(output):
    return {(uuid.upper(), arch) for uuid, arch in
            re.findall(r"UUID: ([0-9A-Fa-f-]+) \(([^)]+)\)", output)}


def uuids(path):
    return parse_uuids(command("xcrun", "dwarfdump", "--uuid", str(path)))


def linked_frameworks(output):
    return set(re.findall(r"@rpath/([^/\s]+)\.framework/", output))


def matches(binary_uuids, symbol_uuids):
    return bool(binary_uuids) and binary_uuids.issubset(symbol_uuids)


def empty_text_section(output):
    sizes = re.findall(r"sectname __text\s+segname __TEXT\s+addr \S+\s+size (0x[0-9a-fA-F]+)", output)
    return bool(sizes) and all(int(size, 16) == 0 for size in sizes)


def audit(archive, roots, copy=False):
    apps = archive / "Products" / "Applications"
    targets = list(apps.glob("*.app"))
    if not targets:
        raise ValueError("Archive has no application")
    targets += [p for app in list(targets) for p in app.glob("PlugIns/*.appex")]
    linked = set()
    binaries = []
    for bundle in targets:
        import plistlib
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        binary = bundle / info["CFBundleExecutable"]
        binaries.append((binary, False))
        linked |= linked_frameworks(command("otool", "-L", str(binary)))
        for framework in bundle.glob("Frameworks/*.framework"):
            binary = framework / framework.stem
            if binary.exists():
                binaries.append((binary, True))
                linked |= linked_frameworks(command("otool", "-L", str(binary))) - {framework.stem}
    candidates = list((archive / "dSYMs").glob("*.dSYM"))
    for root in roots:
        if root.exists():
            candidates.extend(root.rglob("*.dSYM"))
    index = [(p, uuids(p)) for p in dict.fromkeys(candidates)]
    report = []
    for binary, framework in binaries:
        expected = uuids(binary)
        item = {"binary": binary.name, "uuids": sorted(expected)}
        match = next((p for p, ids in index if matches(expected, ids)), None)
        if match:
            item["status"] = "matching_symbols"
            item["symbols"] = str(match)
            if copy and not match.is_relative_to(archive):
                destination = archive / "dSYMs" / match.name
                if destination.exists():
                    if not matches(expected, uuids(destination)):
                        raise ValueError(f"Refusing to replace conflicting symbols: {destination}")
                else:
                    shutil.copytree(match, destination)
        elif framework and binary.name not in linked and empty_text_section(command("otool", "-l", str(binary))):
            item["status"] = "unlinked_resource_placeholder_no_separate_code"
        else:
            item["status"] = "missing_matching_symbols"
            if not framework:
                raise ValueError(f"Application symbols missing or wrong UUID: {binary}")
        report.append(item)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--search-root", type=Path, action="append", default=[])
    parser.add_argument("--copy", action="store_true")
    args = parser.parse_args()
    print(json.dumps(audit(args.archive.resolve(), args.search_root, args.copy), indent=2))


if __name__ == "__main__":
    main()
