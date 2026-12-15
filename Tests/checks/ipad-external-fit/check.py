"""Compile the app's layout policy and coordinate transforms without running UIKit."""
from pathlib import Path
import subprocess
import sys

here = Path(__file__).resolve().parent
client = here.parents[2] / 'iOSClient'
out = Path(sys.argv[1]).resolve()
source = (client / 'StreamScreen.swift').read_text()
start = source.index('enum ExternalPictureFit {')
policy = out / 'ExternalPictureFit.swift'
policy.write_text('import Foundation\n' + source[start:source.index('\n}', start) + 2])
files = [client / (name + '.swift') for name in
         ('PictureFit', 'StreamZoom', 'FullScreenPolicy', 'DuoPosture', 'PhonePortraitLayout')]
subprocess.run(['xcrun', 'swiftc', '-module-cache-path', out / 'modules', *files,
                policy, here / 'main.swift', '-o', out / 'external-fit'], check=True)
subprocess.run([out / 'external-fit'], check=True)
