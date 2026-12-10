#!/usr/bin/env python3
import hashlib
import atexit
import json
from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import shutil
import sys
import tempfile

root = Path(__file__).resolve().parents[3]
output = Path(sys.argv[1]).resolve()
fixture = Path(tempfile.mkdtemp(prefix="source-identity-fixture-", dir=output))
atexit.register(shutil.rmtree, fixture)
script = root / "Scripts/ipad-source-identity.py"


def git(*args):
    return subprocess.check_output(["/usr/bin/git", "-C", str(fixture), *args], stderr=subprocess.STDOUT).decode().strip()


def run(*args, success=True):
    result = subprocess.run([sys.executable, str(script), "--repo", str(fixture), *map(str, args)], capture_output=True, text=True)
    assert (result.returncode == 0) == success, result.stdout + result.stderr
    return result


git("init", "-q")
(fixture / "source.txt").write_text("fixture source\n")
git("add", "source.txt")
git("-c", "user.name=CCR 검사", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "소스 식별 fixture")
commit, tree = git("rev-parse", "HEAD"), git("rev-parse", "HEAD^{tree}")
base = output / "base-info.plist"
built = output / "built-info.plist"
base.write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.ambrion.sillcanvas.ipad", "CFBundleVersion": "62"}))
args = ["--base", base, "--output", built]
run(*args, "--configuration", "Release")
metadata = plistlib.loads(built.read_bytes())
assert (metadata["CCRSourceCommit"], metadata["CCRSourceTree"]) == (commit, tree)
assert metadata["CCRSourceIdentityVerified"] is True
run("--verify-built", built)
custom = output / "custom-info.plist"
custom.write_bytes(plistlib.dumps(dict(metadata, CCRTestRuntime="preserved")))
custom_hash = hashlib.sha256(custom.read_bytes()).hexdigest()
run(*args, "--selected-info", custom, "--configuration", "Debug")
assert plistlib.loads(built.read_bytes())["CCRTestRuntime"] == "preserved"
assert hashlib.sha256(custom.read_bytes()).hexdigest() == custom_hash
custom.write_bytes(plistlib.dumps(dict(metadata, CCRSourceTree="e" * 40)))
run(*args, "--selected-info", custom, "--configuration", "Debug", success=False)
run("--verify-built", custom, success=False)
run(*args, "--selected-info", base, "--configuration", "Debug", success=False)
(fixture / "untracked.txt").write_text("unverified input")
before = built.read_bytes()
run(*args, "--configuration", "Release", success=False)
assert built.read_bytes() == before
run(*args, "--configuration", "Debug")
unverified = plistlib.loads(built.read_bytes())
assert unverified["CCRSourceIdentityVerified"] is False
assert "CCRSourceCommit" not in unverified and "CCRSourceTree" not in unverified
run("--verify-built", built, success=False)
run(*args, "--selected-info", custom, "--configuration", "Debug", success=False)

project = plistlib.loads(subprocess.check_output(["/usr/bin/plutil", "-convert", "xml1", "-o", "-", str(root / "iOSClient/Sill.xcodeproj/project.pbxproj")]))
objects = project["objects"]
target = next(value for value in objects.values() if value.get("isa") == "PBXNativeTarget" and value.get("name") == "Sill")
phases = [objects[ref] for ref in target["buildPhases"]]
identity_phase = next(phase for phase in phases if phase.get("name") == "Prepare iPad source identity")
assert "ipad-source-identity.py" in identity_phase["shellScript"]
assert identity_phase["outputPaths"] == ["$(DERIVED_FILE_DIR)/CCR-Source-Info.plist", "$(DERIVED_FILE_DIR)/CCR-Source-Info.pending.plist"]
config_list = objects[target["buildConfigurationList"]]
for reference in config_list["buildConfigurations"]:
    settings = objects[reference]["buildSettings"]
    assert settings["INFOPLIST_FILE"] == "$(DERIVED_FILE_DIR)/CCR-Source-Info.plist"
    assert settings["CCR_SOURCE_BASE_INFOPLIST_FILE"] in ["Info-Debug.plist", "Info.plist"]
sources = next(phase for phase in phases if phase["isa"] == "PBXSourcesBuildPhase")
compiled = [objects[objects[ref]["fileRef"]]["path"] for ref in sources["files"]]
for name in ["IPadAppUpdate.swift", "IPadAppUpdateController.swift", "IPadAppUpdateView.swift"]:
    assert compiled.count(name) == 1
print("PASS 실제 metadata 작성·검증 스크립트, 외부 customInfo 보존·불일치 거부, Release dirty 차단, Debug 미검증, 실제 xcodeproj 연결.")

view = (root / "iOSClient/IPadAppUpdateView.swift").read_text()
branch = re.search(r"if controller\.hasApprovalFeed \{(.*?)\n                    \} else \{(.*?)\n                    \}",
                   view, re.S)
assert branch, "피드 유무의 명시적인 View 분기가 필요함"
feed, apple = branch.groups()
assert "controller.checkAndInstall" in feed and ".disabled(!controller.canCheck)" in feed
assert "controller.message" in feed and "controller.checkAndInstall" not in apple
assert 'Button("TestFlight에서 업데이트 확인"' in apple and ".disabled(isOpeningTestFlight)" in apple
assert "@State private var isOpeningTestFlight" in view and "@State private var testFlightMessage" in view
handoff = view.split("private func openTestFlight() {", 1)[1].split("\n    private func", 1)[0]
assert handoff.index("guard !isOpeningTestFlight") < handoff.index("isOpeningTestFlight = true") < handoff.index("openURL(")
assert "openURL(IPadAppUpdatePolicy.officialTestFlightURL) { accepted in" in handoff
assert "isOpeningTestFlight = false" in handoff and "testFlightMessage = accepted" in handoff
assert "열기 요청을 전달했습니다" in handoff and "열지 못했습니다" in handoff
assert "controller." not in handoff
assert all(name not in view for name in ["URLSession", "UserDefaults", "FileManager"])
print("PASS View 소스의 피드/Apple 분리, 고정 URL 상수 연결, 열기 중복 차단·접수/실패 피드백 배선. 실제 UI 열기는 미실행.")

release_notes_file = root / "iOSClient/IPadReleaseNotes.json"
validate_release_notes = runpy.run_path(str(script))["validate_release_notes"]
assert "CCR_CHECK_IPAD_RELEASE_NOTES=YES" in identity_phase["shellScript"]
assert "$(SRCROOT)/IPadReleaseNotes.json" in identity_phase["inputPaths"]
for native in (value for value in objects.values() if value.get("isa") == "PBXNativeTarget"):
    resources = [objects[ref] for ref in native["buildPhases"] if objects[ref]["isa"] == "PBXResourcesBuildPhase"]
    paths = [objects[objects[ref]["fileRef"]]["path"] for phase in resources for ref in phase["files"]]
    assert paths.count(release_notes_file.name) == (1 if native == target else 0)
for reference in config_list["buildConfigurations"]:
    config = objects[reference]
    if config["name"] == "Release":
        settings = config["buildSettings"]
        validate_release_notes(release_notes_file, str(settings["MARKETING_VERSION"]), str(settings["CURRENT_PROJECT_VERSION"]))
notes = json.loads(release_notes_file.read_text(encoding="utf-8"))
newest = notes[0]
assert 'NavigationLink {' in view and 'Label("업데이트 노트"' in view
assert 'controller.installed.version == note.version, controller.installed.build == note.build' in view
assert 'Bundle.main.url(forResource: "IPadReleaseNotes", withExtension: "json")' in view

def invalid_notes(items, version, build):
    candidate = output / "invalid-release-notes.json"
    candidate.write_text(json.dumps(items), encoding="utf-8")
    try:
        validate_release_notes(candidate, version, build)
    except ValueError:
        return
    raise AssertionError("잘못된 업데이트 노트를 수용했습니다.")

invalid_notes(notes, newest["version"], str(int(newest["build"]) + 1))
invalid_notes([newest, *notes], newest["version"], newest["build"])
invalid_notes(list(reversed(notes)), newest["version"], newest["build"])
invalid_notes([dict(newest, changes=[" "])], newest["version"], newest["build"])
print("PASS iPad 전용 노트 리소스, 실제 Release 버전·빌드, 누락·중복·순서·빈 변경 내역 거부, 업데이트 View 연결.")
