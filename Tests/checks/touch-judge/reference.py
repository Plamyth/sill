"""The macOS 27 touch reference (docs/macos27-touch-reference.md) against the app: every row judged possible (가능)
or approximate (근사) says in its "Sill 구현" cell either what does it, as `identifiers` each found in the app's or
the host's Swift sources, or "미구현(" and why. Every other row says something too. usage: reference.py ROOT"""
import glob, os, re, sys

root = sys.argv[1] if len(sys.argv) > 1 else os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
table = os.path.join(root, "docs", "macos27-touch-reference.md")
sources = "\n".join(open(f, encoding="utf-8").read()
                    for f in glob.glob(os.path.join(root, "iOSClient", "*.swift")) + glob.glob(os.path.join(root, "Sources", "**", "*.swift"), recursive=True))

failures = checks = 0
def check(ok, what):
    global failures, checks
    checks += 1
    if not ok:
        failures += 1
        print("FAIL " + what)

rows = {}
header = None
for line in open(table, encoding="utf-8"):
    line = line.rstrip("\n")
    if line.startswith("| # |"):
        header = [c.strip() for c in line.strip("|").split("|")]
        continue
    m = re.match(r"\| (\d+) \|", line)
    if m and header:
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        rows[int(m.group(1))] = cells

check(header is not None and header[-1] == "Sill 구현", f"the table's last column is Sill 구현: {header}")
check(sorted(rows) == list(range(1, len(rows) + 1)) and len(rows) >= 60, f"rows 1 to 60 or more, each once: {sorted(rows)}")
verdict_at = header.index("판정") if header and "판정" in header else 5
implemented = unimplemented = 0
for n, cells in sorted(rows.items()):
    check(len(cells) == len(header), f"row {n}: {len(cells)} cells, the header has {len(header)}")
    if len(cells) != len(header):
        continue
    verdict, cell = cells[verdict_at], cells[-1]
    check(cell != "", f"row {n}: an empty Sill 구현 cell")
    if not (verdict.startswith("가능") or verdict.startswith("근사")):
        continue
    if cell.startswith("미구현("):
        reason = cell[len("미구현("):]
        check(")" in reason and len(reason.split(")")[0].strip()) >= 10, f"row {n} ({verdict}): 미구현 without its reason: {cell}")
        unimplemented += 1
        continue
    names = re.findall(r"`([^`]+)`", cell)
    check(names, f"row {n} ({verdict}): names nothing that does it, and does not say 미구현(이유): {cell}")
    for name in names:
        base = re.split(r"[(.:]", name)[0]
        check(re.search(r"\b" + re.escape(base) + r"\b", sources) is not None, f"row {n}: `{name}` is not in the sources")
    implemented += 1

print(f"touch reference: {implemented} rows done, {unimplemented} not done with a reason ({checks} checks, {failures} failed)")
sys.exit(0 if failures == 0 else 1)
