# ddg-check-pir in a VM

`--target vm-1` (or `vm` for the first free VM) runs the macOS `selftest` and `run` in a local VM set up as
`.agents/skills/verify-macos-browser/VM-SETUP.md` describes, so runs stay off your screen and two can run at once.

```sh
python3 .claude/skills/ddg-check-pir/pir.py build --platform macos --target vm
python3 .claude/skills/ddg-check-pir/pir.py selftest --platform macos --target vm-1 --evidence-dir ~/pir-runs/evidence
```

`build --target vm` builds the CI configuration, signed with Developer ID, under `DerivedData/ddg-check-pir/vm/`, with
DEBUG, `PIR_DEBUG_TOOLING` and `-Onone` passed to every target, and refuses an agent without the debug tooling. Each
attempt reserves and resets the VM through the harness's `verify.sh vm`, copies the browser over ssh, opens the
embedded agent in the VM's GUI session with the local flags and `PIR_DEBUG_*` environment, and forwards the debug port
with `ssh -L`. The environment, and a supplied token with it, goes over ssh's stdin, never into ssh arguments. Before
cleanup it copies snapshots, the agent's stdout and stderr, and its unified log (`vm-agent-unified.log`) back, then
stops the agent, deletes the VM copy and releases the VM. A token found in that log is redacted and the run is
inconclusive.

The VM reaches this Mac's services only through a tunnel. For pir-fake-broker on ports 3000 and 3001, keep
`ssh -N -R 3000:localhost:3000 -R 3001:localhost:3001 vm-1` open during the run. ssh to the VM runs outside Claude
Code's sandbox. If a keychain dialog blocks the agent, answer it in the VM window (VM-SETUP.md step 4). Scheduler
commands don't take `--target` yet.
