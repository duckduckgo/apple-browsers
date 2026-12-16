# Review GitHub Actions changes

Use Python 3.9 or later, [Projections](https://github.com/githubnext/projections/releases/tag/v0.7.0)
(tested with 0.7.0) and Chrome, Chromium or Edge. Run the commands from the repository root.

## Run the demo

```sh
python3 scripts/ci-projections/generate.py --demo
```

Open the printed `ci-projections-demo.html` file. Select a diagram to enlarge it.
The demo uses two merged PRs from your local Git history.

- [#8928](https://github.com/duckduckgo/apple-browsers/pull/8928) switched macOS UI tests to PR labels and added a workflow to sync the labels.
- [#9229](https://github.com/duckduckgo/apple-browsers/pull/9229) split the iOS unit test job into separate build and test steps.

Each PR has a directory next to the report. It contains an interactive HTML viewer, a PNG and a JSON comparison for each workflow.
Open `pr-8928/macos_ui_tests.yml.html` to switch between the diff and the two workflow versions.

The report shows declared triggers, jobs, matrices and dependencies.
It does not evaluate conditions or predict run times.
Check the YAML for changes to scripts, concurrency and other settings the graph can omit.
For example, the concurrency change in `macos_run_ui_test.yml` appears under **Review YAML**.

## Compare your branch

```sh
# Include local edits and new, untracked workflows.
python3 scripts/ci-projections/generate.py

# Compare only committed changes.
python3 scripts/ci-projections/generate.py origin/main HEAD
```

The first argument defaults to `origin/main`. The script starts at the common ancestor of the two revisions.
It uses local Git references and does not fetch changes.
It treats a rename as a removal and an addition.

The script creates a temporary definition for each changed workflow under `.github/projections/`.
It uses the built-in `github-actions-jobs` extractor without `--trust`.
It writes each report to a new directory under `build/ci-projections/`.
It does not run workflows or publish files.

## Attach a report to a PR

Install [GitHub's PR artifact extension](https://github.com/github/gh-pr-artifact) once.

```sh
gh extension install github/gh-pr-artifact
```

Check the report before you share it. Set `PR_URL` to the open PR's URL and `REPORT_PATH` to the printed HTML path.

For the demo, publish `ci-projections-demo.html`. GitHub associates the demo with the current PR head.
The report identifies the two historical comparisons.

```sh
gh pr-artifact publish "$PR_URL" "$REPORT_PATH"
```

For a workflow change, generate `ci-changes.html` with the PR's base and head commits.
Set `COMPARED_HEAD` to the full commit ID that the generator prints.

```sh
gh pr-artifact publish "$PR_URL" "$REPORT_PATH" --commit "$COMPARED_HEAD"
```

Check the **Artifacts** tab on the PR.

## Test the generator

```sh
python3 scripts/ci-projections/test_generate.py
```
