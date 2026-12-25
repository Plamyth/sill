#!/bin/bash
# The menu bar icon's process (MenuIconProcess, SillMenuIcon): it takes looks, survives a line it cannot read and ends with
# the app; one that ends is started again, and one that keeps ending is given up for the app's own item. Shows an icon in
# this Mac's menu bar for about two seconds.
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
A=Sources/SillMenuBar
swiftc -O Sources/SillMenuIcon/main.swift $A/StatusGlyph.swift $A/MenuIconLook.swift -o "$out/SillMenuIcon"
swiftc -O $A/MenuIconProcess.swift $A/MenuIconLook.swift "$here/main.swift" -o "$out/check"
"$out/check" "$out"
