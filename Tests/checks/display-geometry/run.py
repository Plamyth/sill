#!/usr/bin/env python3
import argparse
from pathlib import Path
import json
import os
import subprocess

ROOT = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent


def block(source, marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


parser = argparse.ArgumentParser(description='Run the host display geometry check.')
parser.add_argument('--output', type=Path, help='Write this run to an isolated output directory.')
args = parser.parse_args()
if args.output is not None:
    output = args.output.resolve()
else:
    route = json.loads(subprocess.check_output([
        '/Users/ambrion/.local/bin/storage-route', 'path', 'development-output', '--project', 'CCR-Vision'
    ]))
    output = Path(route['path']) / 'spatial-monitors-20261209/host'
scratch = output / 'geometry-check'
scratch.mkdir(parents=True, exist_ok=True)
environment = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
catalog = (ROOT / 'Sources/SillHost/WindowCatalog.swift').read_text()
getter = block(catalog, 'func display(id:') + '\n' + block(catalog, 'private func updateDisplays(').replace('private ', '')
getter += '\n' + block(catalog, 'static func role(of id:')
getter += '\n' + block(catalog, 'func role(of id: CGDirectDisplayID) ->')
for name in ['CGDisplayIsActive', 'CGDisplayVendorNumber', 'CGDisplayModelNumber', 'CGMainDisplayID',
             'CGDisplayBounds', 'CGDisplayCreateUUIDFromDisplayID']:
    getter = getter.replace(name + '(', 'fake' + name + '(')
fixture = (HERE / 'main.swift').read_text().replace(
    '// PRODUCT_GETTER', getter + '\n' + block(catalog, 'static func admitsDisplay('))
inputs = []
for source in sorted((ROOT / 'Sources/StreamProtocol').glob('*.swift')):
    if source.name != 'RemoteTLS.swift':
        target = scratch / source.name
        target.write_text(source.read_text())
        inputs.append(str(target))
inventory = scratch / 'DisplayInventory.swift'
inventory.write_text((ROOT / 'Sources/SillHost/DisplayInventory.swift').read_text().replace('import StreamProtocol', ''))
main = scratch / 'main.swift'
main.write_text(fixture)
command = ['xcrun', 'swiftc', '-parse-as-library', '-whole-module-optimization', '-package-name', 'Sill',
           '-module-cache-path', str(scratch / 'module-cache'), *inputs, str(inventory), str(main), '-o', str(scratch / 'checks')]
with (output / 'geometry-check.log').open('w') as log:
    subprocess.run(command, check=True, env=environment, stdout=log, stderr=subprocess.STDOUT)
    symbols = subprocess.check_output(['nm', '-u', str(scratch / 'checks')], text=True)
    assert ' _CGDisplay' not in symbols and ' _CGMainDisplayID' not in symbols, symbols
    log.write('undefined real monitor API symbols=0\n')
    log.flush()
    subprocess.run([str(scratch / 'checks')], check=True, env=environment, stdout=log, stderr=subprocess.STDOUT)
print((output / 'geometry-check.log').read_text())
