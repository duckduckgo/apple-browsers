# Agent worker config

The coding agent's config files. `run_agent.sh` reads both before it starts the agent.

## dstack.json

`run_agent.sh` copies this to `~/.dstack/config.json`. It sets dstack's arena runners and interrogate reviewers to Claude models only, since the worker has no Codex. Other model settings use dstack's defaults, which pick Claude when dstack runs under Claude Code. See dstack's [model config doc](https://dub.duckduckgo.com/duckduckgo/dstack/blob/main/skills/auto/references/models.md) for the format.

## permissions.json

The Claude Code allow and deny rules, in groups. Each group has a `why` that says what its rules are for. Rules use Claude Code's permission rule syntax, e.g. `Bash(git log:*)` or `Read(/path/**)`, and a deny rule wins over an allow rule.

`permissions.py` fills in the `$NAME` placeholders from the environment and fails on an unknown placeholder or a rule with a comma in it (the lists are passed to claude comma-separated).

- `$CHECKOUT` is the target checkout the agent works in
- `$WORKTREES` and `$SCRATCH` are dstack's worktree and scratch dirs under `RUNNER_TEMP`
- `$DSTACK_DIR` is the dstack plugin
- `$IDENTITY_DIR`, `$GH_TOKEN_DIR` and `$AZURE_TOKEN_DIR` hold credentials the agent must not read

To change a rule, edit the group it belongs to, or add a new group with its own `why`. Rules for the credential dirs stay in deny. Check that both lists still render:

```
CHECKOUT=/c WORKTREES=/w SCRATCH=/s DSTACK_DIR=/a IDENTITY_DIR=/i GH_TOKEN_DIR=/g AZURE_TOKEN_DIR=/z python3 scripts/agent-worker/permissions.py allow
CHECKOUT=/c WORKTREES=/w SCRATCH=/s DSTACK_DIR=/a IDENTITY_DIR=/i GH_TOKEN_DIR=/g AZURE_TOKEN_DIR=/z python3 scripts/agent-worker/permissions.py deny
```

If a run was denied something, open `tool-report.md` in that run's evidence. It lists each denial with the deny rule that matched it, or the allow rule to add if nothing allowed it.

## Other settings

The prompts are in [`../prompts/`](../prompts/). The model, max turns and budget are flags in `run_agent.sh`, and the workflow variables `WORKER_MAX_TURNS` and `WORKER_MAX_BUDGET_USD` override turns and budget.
