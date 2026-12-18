# Feature Flag Registry Maintenance

The manual GitHub workflow invokes `registry_maintenance.py`. A second workflow runs `close_removed_flags.py` on each push to main that changes a flag file: it completes the registry tasks of the flags that push removed, with the same comment the weekly job writes (`rules.removal_close`), and leaves renames to the weekly job. Start at `maintain_registry` to follow a run from open tasks to the writes, report items and held notices in its `RunPlan`. The entry point lists the environment variables for running it locally.

| To change | Start in |
| --- | --- |
| Which tasks qualify, when to suggest cleanup, notice wording or owner limits | `rules.py` |
| Task names, platform hints or action types | `registry_models.py` |
| Matching a task to a flag, or interpreting its state on a given day | `flag_evidence.py` |
| Swift definitions, release tags, moved files or removal history | `flag_code.py` |
| CDN configuration or historical privacy configuration layouts | `remote_config.py` |
| Asana fields, owner lookup, comment retries, reopened tasks or report updates | `asana_registry.py` |
| Public logs, Actions summaries or the local Markdown report | `registry_output.py` |
| Completing tasks right after a flag removal merges | `close_removed_flags.py` |

`plan_task` asks for historical evidence as each rule needs it. `select_run_plan` orders task changes before selected notices. `AsanaRegistry.apply` owns the dry-run write guard and applies the shared report last on full runs. Keeping the comment and its follow-up write together lets a retry recognize an existing comment and finish updating the task. The separate Feature Flag Cleanup workflow handles flags queued through Auto Removal.

Run the same offline tests as CI from the repository root. Tests are grouped by module, with workflow and cross-module behavior in `test_registry_maintenance.py`.

```sh
python3 -m unittest discover -s scripts/feature-flag-registry
python3 -m unittest discover -s scripts/feature-flag-registry -p 'test_rules.py'
```
