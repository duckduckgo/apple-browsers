#!/usr/bin/env python3
"""Generate local GitHub Actions comparisons and one self-contained PR artifact."""

import argparse
import base64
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
        image = output / f"{name}.png"
        subprocess.run([
            "projections", "compare", f"{base}..{head}" if head else base,
            "-p", projection.name, "--definition-revision", "working-tree",
            "--output", document, "--html", output / f"{name}.html", "--png", image, "--fit",
        ], check=True)
    finally:
        config.unlink(missing_ok=True)
        projection.rmdir()
    return json.loads(document.read_text()), image


def trigger_changes(before, after):
    def events(extraction):
        trigger = next((item["data"] for item in extraction["entities"] if item["kind"] == "trigger"), {})
        return {event["event"]: {f["key"]: f["values"] for f in event.get("filters", [])}
                for event in trigger.get("events", [])}

    old, new = events(before), events(after)
    for event in sorted(old.keys() | new.keys()):
        if event not in old:
            yield f"Added {event}"
        elif event not in new:
            yield f"Removed {event}"
        elif old[event] != new[event]:
            left, right = old[event], new[event]
            for key in sorted(left.keys() | right.keys()):
                if key not in left:
                    yield f"Added {event} {key} filter"
                elif key not in right:
                    yield f"Removed {event} {key} filter"
                elif left[key] != right[key]:
                    yield f"{event} {key} · {', '.join(left[key])} → {', '.join(right[key])}"


def describe_changes(comparison):
    before = comparison["before"]["extraction"]
    after = comparison["after"]["extraction"]
    entities = {item["id"]: item for side in (before, after) for item in side["entities"]}
    workflow = entities.get("trigger:on", {}).get("data", {}).get("workflow")
    if before["presence"] == "absent":
        status = "Added"
    elif after["presence"] == "absent":
        status = "Removed"
    else:
        status = "Modified"

    changes = comparison["comparison"]["changes"]
    if not changes:
        return workflow, "Review YAML", "The file changed, but Projections found no change to the workflow graph."

    triggers = "".join(f"<p>{escape(line)}</p>" for line in trigger_changes(before, after))
    lines = []
    for change in changes:
        if change["collection"] != "entities":
            continue
        item = entities[change["id"]]
        if item["kind"] != "trigger":
            lines.append(f'<li class="{change["status"]}">{change["status"].title()} · {escape(item["label"])}</li>')
    dependencies = sum(c["id"].startswith("precedes:") for c in changes)
    if dependencies:
        lines.append(f'<li>Changed dependencies · {dependencies}</li>')
    return workflow, status, triggers + "<ul>" + "".join(lines) + "</ul>"


def section(path, comparison, image):
    workflow, status, summary = describe_changes(comparison)
    graph = ""
    if comparison["comparison"]["changes"]:
        data = base64.b64encode(image.read_bytes()).decode("ascii")
        graph = f"""
        <label>
          <input type="checkbox"> View at full size
          <span><img src="data:image/png;base64,{data}" alt="Workflow changes for {escape(path)}"></span>
        </label>"""
    return f"""
    <section>
      <header><h3>{escape(workflow or Path(path).stem)}</h3><b>{status}</b></header>
      <code>{escape(path)}</code>
      <div>{summary}</div>
      {graph}
    </section>"""


def workflow_sections(paths, base, head, output):
    sections = []
    unmodeled = []
    for path in paths:
        print(f"Comparing {path}", flush=True)
        comparison, image = compare(path, base, head, output)
        group = sections if comparison["comparison"]["changes"] else unmodeled
        group.append(section(path, comparison, image))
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
        sections.append(f"<h2>PR #{number} · {title}</h2><code>{base[:12]} → {head[:12]}</code>")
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
        subtitle = "Two examples from merged pull requests. The diagrams show the original workflow changes."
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
