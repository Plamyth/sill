from pathlib import Path
import argparse
import hashlib
import json
import subprocess

ROOT = Path(__file__).resolve().parents[3]
SOURCE = 'Sources/SillHost/WindowSizer.swift'
BASE = 'abfde02de93749985d7c33872aa307d71880f1db'
parser = argparse.ArgumentParser()
parser.add_argument('--output', required=True, type=Path)
parser.add_argument('--baseline', action='store_true')
args = parser.parse_args()
out = args.output.resolve()
base = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-dock-front-20261212/top-window252')
assert base in out.parents
out.mkdir(parents=True, exist_ok=True)
source = subprocess.check_output(['git', 'show', BASE + ':' + SOURCE], cwd=ROOT).decode() if args.baseline else (ROOT / SOURCE).read_text()


def function(signature):
    start = source.index(signature)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


element = function('    func element(for window:')
matcher = function('    private static func axWindow(matching window:')
call = 'element(for: window, input: true' + ('' if args.baseline else ', allowTitleMismatch: true') + ')'
fixture = ROOT / 'Tests/checks/app-activation/InputMatcherFixture.swift'
program = fixture.read_text().replace('__PRODUCTION_ELEMENT__', element).replace('__PRODUCTION_AX_WINDOW__', matcher).replace('__ACTIVATION_CALL__', call)
generated = out / 'input-matcher.swift'
generated.write_text(program)
records = []
commands = [('compile', ['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str(out / 'module-cache'), str(generated), '-o', str(out / 'input-matcher')]),
            ('checks', [str(out / 'input-matcher')])]
for name, command in commands:
    log = out / (name + '.log')
    with log.open('w') as stream:
        result = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT)
    records.append(dict(name=name, exitCode=result.returncode, logSHA256=hashlib.sha256(log.read_bytes()).hexdigest()))
    print(name, result.returncode, flush=True)
    if result.returncode:
        print(log.read_text()[-5000:])
        break
receipt = dict(baseline=args.baseline, base=BASE, productionSourceSHA256=hashlib.sha256(source.encode()).hexdigest(),
               extractedElementSHA256=hashlib.sha256(element.encode()).hexdigest(), extractedMatcherSHA256=hashlib.sha256(matcher.encode()).hexdigest(),
               fixtureSHA256=hashlib.sha256(fixture.read_bytes()).hexdigest(), records=records,
               actualNativeEffects=0, actualAppOrServiceLaunch=0, actualGUI=0, committed=False)
(out / 'checks.json').write_text(json.dumps(receipt, indent=2) + '\n')
raise SystemExit(records[-1]['exitCode'])
