"""The standing work screen's lifecycle in ExtendedDesktop.swift: each mutant changes it in one place and must fail
Tests/checks/extended-desktop (run.py --local-sdk). usage: mutants.py"""
import subprocess, shutil, sys, os
root=os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))
S=os.path.join(root, '.build', 'checks', 'extended-desktop')
os.makedirs(S, exist_ok=True)
p=os.path.join(root,'Sources/SillHost/ExtendedDesktop.swift'); orig=open(p).read()
M={'E1 not kept when stood':('if self.requesters.isEmpty { self.kept = token }',''),
   'E2 no stand again after leave':('if let standing { standUp(standing) }       // the work screen stands again for the next iPad',''),
   'E3 failed, not idle, with no device':('retire(to: anyDevice ? .failed(bounded) : .idle)','retire(to: .failed(bounded))'),
   'E4 extra screen kept with no device':('if self.requesters.isEmpty && !working {','if false {'),
   'E5 no work with no device':('anyDevice: !self.requesters.isEmpty) }','anyDevice: true) }'),
   'E6 no remade after loss':('self?.standUp(standing)','_ = self'),
   'E7 kept display reused never':('            case .reuse:\n                kept = nil\n','            case .reuse:\n                kept = nil; retire(to: .idle)\n')}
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
