"""Test shipping HostSettings with the Release Core objects and isolated preference domains."""
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("release_products", type=Path)
parser.add_argument("--settings-source", type=Path, help="compare a candidate in a temporary source directory")
args = parser.parse_args()
products = args.release_products.resolve(strict=True)
names = ["StreamProtocol.o", "SillHostCore.o", "SillAudio.o", "AudioSilence.o"]
objects = [products / name for name in names]
assert all(path.is_file() for path in objects)
modulemap = products.parent.parent / "Intermediates.noindex/GeneratedModuleMaps/AudioSilence.modulemap"
assert modulemap.is_file()
app = ROOT / "Sources/SillMenuBar"
settings = (app / "SettingsWindow.swift").read_text()
tabs = settings[settings.index("enum SettingsTab:"):settings.index("/// Settings, owned by AppKit")]
with tempfile.TemporaryDirectory(prefix="ccr-host-defaults-") as td:
    out = Path(td)
    tab_types = out / "SettingsTab.swift"
    tab_types.write_text(tabs)
    binary = out / "check"
    sources = [args.settings_source or app / "HostSettings.swift", app / "UpdatePolicy.swift", app / "PairingWindowSharing.swift"]
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-package-name", "sill",
                    "-I", products, "-Xcc", "-fmodule-map-file=" + str(modulemap),
                    *sources, tab_types, Path(__file__).with_name("main.swift"),
                    *objects, "-o", binary], check=True)
    for scenario in ("fresh", "existing", "upstream"):
        subprocess.run([binary, scenario], check=True)
