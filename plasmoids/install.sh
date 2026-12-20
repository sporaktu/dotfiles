#!/bin/sh
# KPackage refuses symlinked package files, so plasmoids are copied, not stowed.
set -eu
src="$(cd "$(dirname "$0")" && pwd)"
dest="$HOME/.local/share/plasma/plasmoids"
mkdir -p "$dest"
for d in "$src"/*/; do
    name="$(basename "$d")"
    mkdir -p "$dest/$name"
    cp -rT "$d" "$dest/$name"
    echo "installed $name"
done
