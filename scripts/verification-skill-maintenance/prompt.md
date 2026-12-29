Run the maintenance pass on the `$skill` verification skill, so its feature map matches the $platform app on `main`.

- **How:** read `.agents/skills/$skill/SKILL.md`, then run `/dstack:maintain-verification-skill` on `.agents/skills/$skill`: index hygiene, a source read of every feature file, a live pass that drives every feature, then triage.
- **Scope:** change only files inside `.agents/skills/$skill/`. Change no product code, and commit no proof evidence.
- **Clean:** if every feature file still matches the app, open no PR. Comment on this task with the outcome and the coverage per feature file, then complete it.
- **Changed:** open one PR with the proven map, doc or harness corrections, with the evidence in the PR format.
- **Blocked or a product regression:** never change the map to match broken behavior. Open no PR for it; comment on this task with what failed, on which device and in which feature file, and leave the task open.
- **Cost:** in the task comment or the PR body, record the run's tokens and wall-clock minutes, so the cadence can be set from data.
