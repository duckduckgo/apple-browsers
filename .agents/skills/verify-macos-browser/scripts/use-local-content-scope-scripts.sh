#!/usr/bin/env bash
set -euo pipefail

pin=SharedPackages/BrowserServicesKit/Package.swift
resolved=macOS/DuckDuckGo-macOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
root=$(pwd -P)
key=$(printf '%s' "$root" | shasum -a 256 | cut -d' ' -f1)
saved="${VERIFY_MACOS_HOME:-$HOME/.ddg-verify-macos}/local-content-scope-scripts/$key"
die() { echo "$*" >&2; exit 1; }

case "${1:-}" in
restore)
    [[ -f "$saved/Package.swift" ]] || die "nothing to restore"
    [[ -f "$saved/owner" && "$(cat "$saved/owner")" == "$root" ]] || die "saved copy belongs to another checkout"
    [[ -f "$saved/Package.resolved" ]] || die "saved copy is incomplete"
    cmp -s "$pin" "$saved/local.swift" || die "Package.swift changed after switching. Keep your edits and reconcile with $saved before restoring."
    cp "$saved/Package.swift" "$pin"
    if ! cmp -s "$resolved" "$saved/Package.resolved"; then
        cp "$resolved" "$saved/Package.resolved.before-restore"
        echo "Kept the current Package.resolved at $saved/Package.resolved.before-restore" >&2
    fi
    cp "$saved/Package.resolved" "$resolved"
    rm -f "$saved"/{Package.swift,Package.resolved,owner,local.swift,content-scope-scripts}
    exit 0
    ;;
use)
    [[ -f "$pin" && -f "$resolved" ]] || die "run from the apple-browsers checkout root"
    [[ ! -e "$saved/Package.swift" ]] || die "already local: run restore first"
    checkout=$(cd "${2:?use requires a content-scope-scripts checkout}" && pwd -P)
    [[ -f "$checkout/Package.swift" ]] || die "no Package.swift in $checkout"
    if [[ ${3:-} == --no-build ]]; then echo "Using $checkout, not rebuilt"
    else (cd "$checkout" && npm run build); fi
    ;;
*) die "usage: $0 use <checkout> [--no-build] | restore" ;;
esac

mkdir -p "$saved"
(set -C; printf '%s\n' "$root" > "$saved/owner") || die "already local: run restore first"
cp "$resolved" "$saved/Package.resolved"
cp "$pin" "$saved/Package.swift"
cp "$pin" "$saved/local.swift"
if [[ ${checkout##*/} != content-scope-scripts ]]; then
    ln -s "$checkout" "$saved/content-scope-scripts"
    checkout="$saved/content-scope-scripts"
fi

python3 -I - "$pin" "$checkout" "$saved/local.swift" <<'PY'
import json
import os
from pathlib import Path
import re
import sys

pin = Path(sys.argv[1])
checkout = Path(sys.argv[2])
relative = os.path.relpath(checkout.parent.resolve() / checkout.name, pin.parent)
pattern = r'(?m)^([ \t]*)\.package\(url: "https://github\.com/duckduckgo/content-scope-scripts\.git",.*$'
line = f'.package(path: {json.dumps(relative, ensure_ascii=False)}),'
text, count = re.subn(pattern, lambda match: match[1] + line, pin.read_text())
if count != 1:
    sys.exit(f"expected one content-scope-scripts pin in {pin}, found {count}")
Path(sys.argv[3]).write_text(text)
pin.write_text(text)
PY
