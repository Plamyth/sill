"""The standing work screen's lifecycle in ExtendedDesktop.swift: each mutant changes it in one place and must fail
Tests/checks/extended-desktop (run.py --local-sdk). usage: mutants.py"""
import subprocess, shutil, sys, os
root=os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))
S=os.path.join(root, '.build', 'checks', 'extended-desktop')
os.makedirs(S, exist_ok=True)
p=os.path.join(root,'Sources/SillHost/ExtendedDesktop.swift'); orig=open(p).read()
M={'E1 not kept when stood':('if place == .rest { kept = .resting } else { publishID(display.id) }','publishID(display.id)'),
   'E2 no stand again after leave':('if let standing { standUp(standing) }       // the work screen stands again for the next iPad',''),
   'E3 failed, not idle, with no device':('retire(to: anyDevice ? .failed(bounded) : .idle)','retire(to: .failed(bounded))'),
   'E4 extra screen kept with no device':('guard rests else { fail("the work screen could not rest", token: token); return }',''),
   'E5 no rest with no device':('anyDevice: !requesters.isEmpty)','anyDevice: true)'),
   'E6 no remade after loss':('self?.standUp(standing)','_ = self'),
   'E7 kept display reused never':('            case .reuse:\n','            case .reuse:\n                retire(to: .idle)\n'),
   'E8 the Mac never gets its screen back':('            self.kept = .resting\n            self.publishID(nil)\n','            return\n'),
   'E9 a resting display is still a source':('            self.kept = .resting\n            self.publishID(nil)\n','            self.kept = .resting\n'),
   'E10 a turning display is a lost one':('guard creation == nil else { return } ',''),
   'E11 a resting display is taken as it is':('if was == .resting, let resource {','if false, let resource {'),
   'E12 a rest ends after a device is back':('                    creation?.cancel()\n                    let token','                    let token'),
   'E14 it rests along an edge':('i.isNull || (i.width < 0.5 && i.height < 0.5)','i.isNull || i.width < 0.5 || i.height < 0.5'),
   'E13 leaving without a size drops the display':('if kept != nil { return }       // it left before it took the kept display','')}
caught=0
try:
  for n,(a,b) in M.items():
    assert orig.count(a)==1,n
    open(p,'w').write(orig.replace(a,b))
    out=os.path.join(S,'edm'); shutil.rmtree(out,ignore_errors=True)
    r=subprocess.run(['python3','-B','Tests/checks/extended-desktop/run.py','--local-sdk','--output-dir',out],cwd=root,capture_output=True,text=True)
    log=open(os.path.join(out,'checks.log')).read() if os.path.exists(os.path.join(out,'checks.log')) else r.stderr
    ok=r.returncode!=0; caught+=ok
    print(('caught ' if ok else 'MISSED ')+n, [l for l in log.splitlines() if 'FAIL' in l or 'error' in l][:1])
finally:
  open(p,'w').write(orig)
print(f"{caught} of {len(M)} mutants caught")
sys.exit(0 if caught == len(M) else 1)
