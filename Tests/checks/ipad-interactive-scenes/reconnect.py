#!/usr/bin/env python3
"""Local extraction checks only: no Mini, actual socket, device, UI, credential or release action."""
from pathlib import Path
import argparse,hashlib,json,os,subprocess
root=Path(__file__).resolve().parents[3]
parser=argparse.ArgumentParser();parser.add_argument('output',type=Path);args=parser.parse_args()
route=json.loads(subprocess.check_output(['/Users/ambrion/.local/bin/storage-route','path','development-output','--project','BT_CCR-ipad'],text=True))
out=args.output.resolve();assert out.is_relative_to(Path(route['path']).resolve()) and not out.exists()
out.mkdir(parents=True)
env=dict(os.environ,DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer',PYTHONDONTWRITEBYTECODE='1')
names=['iOSClient/IPadInteractivePolicy.swift','iOSClient/IPadInteractiveScenes.swift','iOSClient/StreamClient.swift',
       'Tests/checks/source-request/Client.swift','Tests/checks/source-request/run.py','Tests/checks/ipad-interactive-scenes/reconnect.swift']
hashes={n:hashlib.sha256((root/n).read_bytes()).hexdigest() for n in names}
commands=[];passed=False
try:
 def run(label,cmd):
  p=subprocess.run(list(map(str,cmd)),cwd=root,env=env,capture_output=True,text=True)
  (out/(label+'.log')).write_text(p.stdout+p.stderr);commands.append({'label':label,'exitCode':p.returncode})
  assert p.returncode==0,label+'\n'+p.stdout+p.stderr
  return p.stdout
 generated=out/'source-request'
 run('extract',['python3','-B',root/'Tests/checks/source-request/transport.py','--suite','client','--preflight','--output',generated])
 sources=sorted((generated/'inputs').glob('*.swift'))
 compiler=['/usr/bin/xcrun','swiftc','-parse-as-library','-swift-version','5','-D','DEBUG','-module-cache-path',out/'modules']
 run('primary-compile',compiler+sources+['-o',out/'primary'])
 primary=run('primary',[out/'primary']).strip();print(primary[-250:])
 run('recovery-compile',compiler+[p for p in sources if p.name!='main.swift']+[Path(__file__).with_suffix('.swift'),'-o',out/'recovery'])
 recovery=run('recovery',[out/'recovery']).strip();print(recovery)
 source=(root/'iOSClient/StreamClient.swift').read_text()
 assert 'if isSecondaryScene { restoreSecondaryDisplay(list, peer: peer); return }' in source
 assert 'secondaryRecovery.cancel()' in source[source.index('func closeSecondaryScene()'):source.index('init(secondaryScene:')]
 assert 'primary?.permitsInteractiveContinuation(candidate)' in (root/'iOSClient/IPadInteractiveScenes.swift').read_text()
 passed=True
finally:
 unchanged=all(hashlib.sha256((root/n).read_bytes()).hexdigest()==h for n,h in hashes.items())
 (out/'result.json').write_text(json.dumps({'passed':passed,'sourceUnchanged':unchanged,'sourceSHA256':hashes,'commands':commands,
  'scope':'actual source selection/recovery helpers and SessionLink with inert auth/UI endpoints; no UIKit/native/Host acceptance'},indent=2)+'\n')
assert unchanged
