#!/usr/bin/env python3
"""Generate local GitHub Actions comparisons and one self-contained PR artifact."""

import argparse
from graphlib import TopologicalSorter
from html import escape
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile


WORKFLOWS = (":(glob).github/workflows/*.yml", ":(glob).github/workflows/*.yaml")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).rstrip("\n")


def changed_workflows(base, head):
    revisions = [base, head] if head else [base]
    paths = git("diff", "--no-renames", "--name-only", "-z", *revisions, "--", *WORKFLOWS)
    if not head:
        paths += git("ls-files", "--others", "--exclude-standard", "-z", "--", *WORKFLOWS)
    return sorted(set(paths.split("\0")) - {""})


def compare(path, base, head, output):
    # Use a local built-in definition even when the compared commits have no projections.
    name = Path(path).name
    slug = re.sub("[^a-z0-9]+", "-", name.lower()).strip("-")
    projection = Path(".github/projections") / f"ci-{slug}"
    projection.mkdir(parents=True)
    config = projection / "projection.json"
    try:
        definition = {
            "id": projection.name,
            "title": Path(path).name,
            "extractor": "github-actions-jobs",
            "inputs": {"workflowPath": path},
            "renderer": "github-actions",
        }
        config.write_text(json.dumps(definition))
        document = output / f"{name}.json"
        subprocess.run([
            "projections", "compare", f"{base}..{head}" if head else base,
            "-p", projection.name, "--definition-revision", "working-tree",
            "--output", document,
        ], check=True)
    finally:
        config.unlink(missing_ok=True)
        projection.rmdir()
    return json.loads(document.read_text())


def workflow(extraction):
    items = {item["id"]: item for item in extraction["entities"]}
    needs = {key: [] for key in items}
    for edge in extraction["relationships"]:
        if edge["kind"] == "precedes":
            needs[edge["to"]].append(edge["from"])

    levels = {}
    for key in TopologicalSorter(needs).static_order():
        levels[key] = 1 + max((levels[parent] for parent in needs[key]), default=0)
    return items, needs, levels


def fields(item, needs):
    if not item:
        return {}
    data = item["data"].copy()
    if item["kind"] == "trigger":
        events = {}
        for event in data.pop("events", []):
            name = event["event"]
            events[name] = None
            for entry in event.get("filters", []):
                events[f'{name} · {entry["key"]}'] = entry["values"]
        return {**events, **data}

    values = {}
    if needs:
        values["Needs"] = sorted(key.removeprefix("job:") for key in needs)
    steps = data.pop("steps", {})
    labels = {"if": "Condition", "name": "Run name", "uses": "Calls", "runsOn": "Runs on",
              "timeoutMinutes": "Timeout in minutes"}
    for key, value in data.items():
        values[labels.get(key, key)] = value
    if steps:
        count = steps.get("run", 0)
        values["Steps"] = f'{steps["total"]} total · {count} run step{"s" if count != 1 else ""}'
        for action in steps.get("actions", []):
            ref = "@" + action["ref"] if action.get("ref") else ""
            values[f'Action · {action["action"]}{ref}'] = f'{action["count"]}×'
    return values


def format_value(value):
    if isinstance(value, list) and all(isinstance(v, str) for v in value):
        value = ", ".join(value)
    elif not isinstance(value, str):
        value = json.dumps(value, ensure_ascii=False)
    return value


def row(label, value, style):
    return f'<div class="{style}"><b>{label}</b><code>{escape(format_value(value))}</code></div>'


def differences(before, after):
    for key in before:
        if key in after and before[key] != after[key]:
            yield f"<p>{escape(key)}</p>"
            yield row("Before", before[key], "was")
            yield row("After", after[key], "now")

    for source, other, label, style in [(before, after, "Removed", "was"), (after, before, "Added", "now")]:
        lines = []
        for key, value in source.items():
            if key not in other:
                lines.append(key if value is None else f"{key} · {format_value(value)}")
        if lines:
            yield row(label, "\n".join(lines), style)


def timeline(before, after):
    old, old_needs, old_level = workflow(before)
    new, new_needs, new_level = workflow(after)
    groups = {}
    for key in sorted(old.keys() | new.keys()):
        item = new.get(key) or old[key]
        left = fields(old.get(key), old_needs.get(key))
        right = fields(new.get(key), new_needs.get(key))
        if left == right and key in old and key in new:
            continue

        identifier = ""
        if item["kind"] == "trigger":
            level, title = 0, "Triggers"
            if not left or not right:
                left.pop("workflow", None)
                right.pop("workflow", None)
        else:
            level = new_level[key] if key in new else old_level[key]
            status = "Added" if key not in old else "Removed" if key not in new else "Modified"
            title = f'{status} · {item["label"]}'
            job_id = key.removeprefix("job:")
            if job_id != item["label"]:
                identifier = f"<small>{escape(job_id)}</small>"
            if status != "Modified" and item["data"].get("name") == item["label"]:
                left.pop("Run name", None)
                right.pop("Run name", None)

        changes = "".join(differences(left, right))
        card = f"<article><h4>{escape(title)}</h4>{identifier}{changes}</article>"
        groups.setdefault(level, []).append(card)
    return "".join(f'<li>{"".join(groups[level])}</li>' for level in sorted(groups))


def section(path, comparison):
    before = comparison["before"]["extraction"]
    after = comparison["after"]["extraction"]
    workflow_name = next((item["data"].get("workflow") for side in (after, before)
                          for item in side["entities"] if item["kind"] == "trigger"), None)
    if not comparison["comparison"]["changes"]:
        status = "Review YAML"
        content = "<p>The file changed, but Projections found no change to the workflow graph.</p>"
    else:
        status = "Modified"
        if before["presence"] == "absent":
            status = "Added"
        elif after["presence"] == "absent":
            status = "Removed"
        cards = timeline(before, after)
        content = f"<ol>{cards}</ol>" if cards else "<p>Review the YAML for changes outside the displayed fields.</p>"
    return f"""
    <section>
      <header><h3>{escape(workflow_name or Path(path).stem)}</h3><b>{status}</b></header>
      <small>{escape(path)}</small>
      {content}
    </section>"""


def workflow_sections(paths, base, head, output):
    sections = []
    unmodeled = []
    for path in paths:
        print(f"Comparing {path}", flush=True)
        comparison = compare(path, base, head, output)
        group = sections if comparison["comparison"]["changes"] else unmodeled
        group.append(section(path, comparison))
    return "".join(sections + unmodeled)


def demo(output):
    examples = [
        (8928, "3121b78e5009bf638331093fa5535bfa61840a6c", "Run macOS UI tests by PR label"),
        (9229, "369c20b5c8a21adfc68c961e8227b92ee6fd9bfb", "Split the iOS unit test build and test steps"),
    ]
    sections = []
    for number, head, title in examples:
        base = git("rev-parse", "--verify", f"{head}^")
        directory = output / f"pr-{number}"
        directory.mkdir()
        sections.append(f"<h2>PR #{number} · {title}</h2><small>{base[:12]} → {head[:12]}</small>")
        sections.append(workflow_sections(changed_workflows(base, head), base, head, directory))
    return "".join(sections)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--demo", action="store_true", help="replay two merged PRs in one report")
    parser.add_argument("base", nargs="?", help="base branch or commit (default origin/main)")
    parser.add_argument("head", nargs="?", help="head branch or commit (default working tree)")
    args = parser.parse_args()
    os.chdir(git("rev-parse", "--show-toplevel"))
    if args.demo and args.base:
        parser.error("--demo uses historical commits and takes no revisions")

    root = Path("build/ci-projections")
    root.mkdir(parents=True, exist_ok=True)
    if args.demo:
        output = Path(tempfile.mkdtemp(dir=root, prefix="demo-"))
        title = "CI projections demo"
        subtitle = "Two examples from merged pull requests."
        sections = demo(output)
    else:
        head = git("rev-parse", "--verify", "--end-of-options", f"{args.head}^{{commit}}") if args.head else None
        base = git("merge-base", "--", args.base or "origin/main", head or "HEAD")
        paths = changed_workflows(base, head)
        if not paths:
            print("No changes to GitHub Actions workflows.")
            return
        output = Path(tempfile.mkdtemp(dir=root, prefix="review-"))
        title = "CI workflow changes"
        subtitle = f"{base[:12]} → {head[:12] if head else 'Working tree'}"
        sections = workflow_sections(paths, base, head, output)

    template = Path(__file__).with_name("report.html").read_text()
    report = output / ("ci-projections-demo.html" if args.demo else "ci-changes.html")
    html = template.replace("{{title}}", title).replace("{{subtitle}}", subtitle).replace("{{sections}}", sections)
    report.write_text(html)
    print(f"PR artifact: {report.resolve()}")
    if args.head:
        print(f"Compared head: {head}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
