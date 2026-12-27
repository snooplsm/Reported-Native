"""Offline release checks. Does not contact Parse, upload, or publish anything."""
import hashlib
import json
from pathlib import Path
import re
import struct
import xml.etree.ElementTree as ET
import zipfile

root = Path(__file__).resolve().parents[1]
properties = dict(line.split('=', 1) for line in (root/'native/gradle.properties').read_text().splitlines() if '=' in line and not line.lstrip().startswith('#'))
version_code = int(properties['reported.versionCode'])
version_name = properties['reported.versionName']
bundle = root / 'native/androidApp/build/outputs/bundle/release/androidApp-release.aab'
failures = []
with zipfile.ZipFile(bundle) as archive:
    names = archive.namelist()
    forbidden = [name for name in names if any(part in name.lower() for part in ('compression-fixture', 'compression-recording', 'compression-demo'))]
    if forbidden:
        failures.append(f'Test media in release: {forbidden}')
    libraries = []
    for name in names:
        if not name.endswith('.so') or '/lib/' not in name:
            continue
        data = archive.read(name)
        if data[:4] != b'\x7fELF':
            failures.append(f'Not an ELF library: {name}')
            continue
        endian = '<' if data[5] == 1 else '>'
        bits = data[4]
        if bits == 2:
            offset = struct.unpack_from(endian+'Q', data, 32)[0]
            entry_size, count = struct.unpack_from(endian+'HH', data, 54)
            align_offset, align_type = 48, 'Q'
        else:
            offset = struct.unpack_from(endian+'I', data, 28)[0]
            entry_size, count = struct.unpack_from(endian+'HH', data, 42)
            align_offset, align_type = 28, 'I'
        aligns = []
        for i in range(count):
            position = offset + i * entry_size
            if struct.unpack_from(endian+'I',data,position)[0] == 1:
                aligns.append(struct.unpack_from(endian+align_type,data,position+align_offset)[0])
        libraries.append({'path':name, 'minLoadAlignment':min(aligns) if aligns else None})
        # Play's 16KB requirement concerns arm64/x86_64 devices.
        if ('/arm64-v8a/' in name or '/x86_64/' in name) and (not aligns or min(aligns) < 16384):
            failures.append(f'64-bit ELF not 16KB aligned: {name}: {aligns}')

config = (root/'native/androidApp/build/generated/source/buildConfig/release/com/reported/nativeandroid/BuildConfig.java').read_text()
def field(name):
    match = re.search(r'\b'+name+r'\s*=\s*([^;]+);',config)
    return match.group(1).strip() if match else None
if field('PARSE_SERVER_URL') != '"https://parseapi.back4app.com"':
    failures.append('Bundled production Parse URL differs from Back4App')
if field('VERSION_CODE') != str(version_code) or field('VERSION_NAME') != json.dumps(version_name):
    failures.append('Release version is incorrect')
if field('DEBUG') != 'false':
    failures.append('Release is debuggable')
if not field('GOOGLE_MAPS_API_KEY') or field('GOOGLE_MAPS_API_KEY') == '""':
    failures.append('Maps key is absent')
if not field('PARSE_APPLICATION_ID') or field('PARSE_APPLICATION_ID') == '""':
    failures.append('Parse app ID is absent')

totals = dict(tests=0, failures=0, errors=0, skipped=0)
for module in ('androidApp','shared'):
    for report in (root/'native'/module/'build/test-results').glob('**/TEST-*.xml'):
        suite = ET.parse(report).getroot()
        for key in totals:
            totals[key] += int(suite.get(key,0))
if totals['failures'] or totals['errors'] or not totals['tests']:
    failures.append(f'Test results: {totals}')
result = {'bundle':str(bundle),'bytes':bundle.stat().st_size,'sha256':hashlib.sha256(bundle.read_bytes()).hexdigest(),
          'versionName':version_name,'versionCode':version_code,'productionDefault':'https://parseapi.back4app.com',
          'testMediaExcluded':not forbidden,'nativeLibraries':libraries,'tests':totals,'failures':failures}
print(json.dumps(result,indent=2))
raise SystemExit(bool(failures))
