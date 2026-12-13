"""Build and verify the iOS browser order file using only Xcode and the Python standard library."""

import os
from pathlib import Path
import re
import subprocess


PAGE_SIZE = 16 * 1024
SCRIPT_DIR = Path(__file__).resolve().parent
SYMBOL = re.compile(r"^(0x[\da-fA-F]+)\s+(0x[\da-fA-F]+)\s+\[\s*\d+\]\s+(.+)$")
AMBIGUOUS = re.compile(r"warning: (.+?) specified in order_file but it exists in multiple")


def read_functions(path):
    """Return the addresses of unambiguous live __TEXT,__text symbols in an Apple link map."""
    functions = {}
    duplicates = set()
    start = end = 0
    with path.open() as lines:
        for line in lines:
            if line.startswith("# Symbols:"):
                break
            if line.split()[-2:] == ["__TEXT", "__text"]:
                address, size = line.split()[:2]
                start = int(address, 16)
                end = start + int(size, 16)
        for line in lines:
            if line.startswith("# Dead Stripped"):
                break
            match = SYMBOL.match(line)
            if not match:
                continue
            address, size, name = match.groups()
            address = int(address, 16)
            if start <= address < end and int(size, 16):
                if name in functions:
                    duplicates.add(name)
                functions[name] = address
    for name in duplicates:
        del functions[name]
    if not functions:
        raise ValueError(f"No live text symbols in {path}")
    return functions


def match_symbols(profile, functions):
    """Remove LLVM's Swift source paths and match the Mach-O spelling, preserving profile order."""
    names = {}
    for line in profile.splitlines():
        if not line or line.startswith("#"):
            continue
        name = line.rsplit(".swift:", 1)[-1]
        if "_" + name in functions:
            name = "_" + name
        if name in functions:
            names[name] = None
    if not names:
        raise ValueError("No profile entries matched the browser executable")
    return list(names)


def link(work, kind, names):
    if not names:
        raise ValueError("No orderable symbols remain")
    path = work / ("DuckDuckGo.order" if kind == "final" else "candidate.order")
    path.write_text("\n".join(names) + "\n")
    subprocess.run([SCRIPT_DIR / "build.sh", kind, path], check=True)
    ambiguous = set()
    with (work / f"{kind}.log").open() as log:
        for line in log:
            if "order_file" not in line or "warning:" not in line:
                continue
            match = AMBIGUOUS.search(line)
            if not match or kind == "final":
                raise ValueError(line.strip())
            ambiguous.add(match[1])
    return ambiguous


def pages(names, functions):
    return len({functions[name] // PAGE_SIZE for name in names})


def verify_order(names, functions):
    if not all(name in functions for name in names):
        raise ValueError("The final executable is missing requested symbols")
    # The linker can coalesce functions. Allow a few exceptions but catch an ignored order file.
    addresses = [functions[name] for name in names]
    pairs = len(addresses) - 1
    ordered = sum(a < b for a, b in zip(addresses, addresses[1:]))
    if pairs < 1 or ordered < 0.95 * pairs:
        raise ValueError(f"Only {ordered}/{pairs} adjacent pairs follow the requested order")


def generate(work):
    baseline = read_functions(work / "baseline.map")
    candidates = match_symbols((work / "training.txt").read_text(), baseline)

    # A unique symbol in the final map can still have definitions in multiple input objects.
    ambiguous = link(work, "candidate", candidates)
    names = [name for name in candidates if name not in ambiguous]
    link(work, "final", names)
    final = read_functions(work / "final.map")
    verify_order(names, final)

    print("Each launch restored an existing tab after onboarding. Profiling stopped when the app became active.")
    print()
    print(f"Generated {len(names):,} symbols. Omitted {len(ambiguous):,} ambiguous linker entries.")
    print()
    print("16 KiB pages containing matched function entry points in the unsigned iPhone build")
    print()
    print("| Simulator launch | Matched symbols | Checked-in order | Proposed order |")
    print("| --- | ---: | ---: | ---: |")
    for n in (1, 2):
        symbols = match_symbols((work / f"check{n}.txt").read_text(), baseline)
        print(f"| {n} | {len(symbols):,} | {pages(symbols, baseline)} | {pages(symbols, final)} |")
    print()
    print("These counts describe code layout. Launch time and page faults were not measured.")


if __name__ == "__main__":
    generate(Path(os.environ["ORDER_FILE_WORK_DIR"]))
