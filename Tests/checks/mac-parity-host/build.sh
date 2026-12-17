#!/bin/bash
# usage: build.sh WT OUT [FILE=OVERRIDE ...]
# Compiles the check with StreamProtocol's sources and Sources/SillHost/MacParityHost.swift as one module
# (-package-name sill; the host file's `import StreamProtocol` stripped). FILE=OVERRIDE (a basename, then a path)
# compiles OVERRIDE in FILE's place, as the mutants do.
WT=$1; OUT=$2; shift 2; T=$(mktemp -d)
cp "$WT"/Sources/StreamProtocol/*.swift "$T"/
for rel in Sources/SillHost/MacParityHost.swift; do
    f="$(basename "$rel")"; src="$WT/$rel"
    for o in "$@"; do [ "${o%%=*}" = "$f" ] && src="${o#*=}"; done
    sed '/^import StreamProtocol$/d' "$src" > "$T/$f"
done
for o in "$@"; do
    f="${o%%=*}"; [ -f "$WT/Sources/StreamProtocol/$f" ] && cp "${o#*=}" "$T/$f"
done
cp "$(dirname "$0")/main.swift" "$T/main.swift"
swiftc -O -package-name sill "$T"/*.swift -o "$OUT" 2>&1 | grep -E "error"; rm -rf "$T"
