#!/usr/bin/env python3
"""Prints the agent's allow or deny list from config/permissions.json as one comma-separated string for claude's
--allowedTools or --disallowedTools, with each $NAME placeholder filled from the environment variable of that name

Usage: permissions.py allow|deny
Env: CHECKOUT, WORKTREES, SCRATCH, DSTACK_DIR, IDENTITY_DIR, GH_TOKEN_DIR, AZURE_TOKEN_DIR
"""

import json, os, string, sys

CONFIG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "config", "permissions.json")


def rules(kind, env):
    """The rules of one list with placeholders filled. A placeholder with no value is an error, so a typo can't turn
    into a rule that matches nothing or too much"""
    with open(CONFIG) as f:
        groups = json.load(f)[kind]
    out = []
    for group in groups:
        for rule in group["rules"]:
            try:
                rule = string.Template(rule).substitute(env)
            except (KeyError, ValueError) as e:
                sys.exit(f"{CONFIG}: {rule!r} in {kind} needs a value for {e}")
            if "," in rule:
                sys.exit(f"{CONFIG}: {rule!r} in {kind} has a comma, which would split it in two")
            out.append(rule)
    return out


if __name__ == "__main__":
    if sys.argv[1:] not in (["allow"], ["deny"]):
        sys.exit(__doc__)
    print(",".join(rules(sys.argv[1], {k: v for k, v in os.environ.items() if v})))
