#!/usr/bin/env python3
"""Compare a Swift package module's public API with its checked-in baseline.

The baseline lists one public symbol per line, sorted, with its declaration.
SPI symbols are excluded. Fails with a diff when the module's public API differs
from the baseline; run with --update to rewrite the baseline after a deliberate change.
"""

import argparse
import difflib
import json
from pathlib import Path
import re
import subprocess
import sys

BASELINE_NAME = "PublicAPI.txt"


def dump_symbol_graph(package):
    command = [
        "swift", "package", "--package-path", str(package), "dump-symbol-graph",
        "--minimum-access-level", "public",
        "--skip-synthesized-members",
        "--skip-inherited-docs",
    ]
    result = subprocess.run(command, capture_output=True, text=True)
    output = result.stdout + result.stderr
    if result.returncode != 0:
        sys.stderr.write(output)
        sys.exit(f"Failed to dump the symbol graph of {package}")
    match = re.search(r"Files written to (.+)", output)
    if not match:
        sys.stderr.write(output)
        sys.exit("Could not find where the symbol graph was written")
    return Path(match.group(1).strip())


def public_symbols(graph_directory, module):
    files = [graph_directory / f"{module}.symbols.json"]
    files += sorted(graph_directory.glob(f"{module}@*.symbols.json"))
    if not files[0].exists():
        sys.exit(f"No symbol graph for module {module} in {graph_directory}")

    lines = set()
    for file in files:
        extended_module = file.name[len(module) + 1:-len(".symbols.json")] if "@" in file.name else None
        graph = json.loads(file.read_text())
        for symbol in graph.get("symbols", []):
            if symbol.get("spi") or symbol.get("accessLevel") not in ("public", "open"):
                continue
            path = ".".join(symbol["pathComponents"])
            if extended_module:
                path = f"{extended_module}:{path}"
            declaration = "".join(fragment["spelling"] for fragment in symbol.get("declarationFragments", []))
            declaration = re.sub(r"\s+", " ", declaration).strip()
            lines.add(f"{symbol['kind']['identifier']} {path} | {declaration}")
    return sorted(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="Path to the Swift package")
    parser.add_argument("module", help="Module whose public API is checked")
    parser.add_argument("--update", action="store_true", help="Rewrite the baseline instead of checking it")
    arguments = parser.parse_args()

    baseline = arguments.package / BASELINE_NAME
    current = public_symbols(dump_symbol_graph(arguments.package), arguments.module)

    if arguments.update:
        baseline.write_text("\n".join(current) + "\n")
        print(f"Wrote {len(current)} public symbols to {baseline}")
        return

    expected = baseline.read_text().splitlines() if baseline.exists() else []
    if expected == current:
        print(f"{arguments.module} public API matches {baseline} ({len(current)} symbols)")
        return

    sys.stdout.writelines(difflib.unified_diff(
        [line + "\n" for line in expected],
        [line + "\n" for line in current],
        fromfile=f"{baseline} (baseline)",
        tofile=f"{arguments.module} (current)",
    ))
    print(f"::error::The public API of {arguments.module} changed. If the change is intended, run "
          f"`scripts/check-public-api.py {arguments.package} {arguments.module} --update` and commit {BASELINE_NAME}.")
    sys.exit(1)


if __name__ == "__main__":
    main()
