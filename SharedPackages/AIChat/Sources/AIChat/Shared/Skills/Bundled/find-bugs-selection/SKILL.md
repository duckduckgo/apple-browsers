---
name: find-bugs-selection
description: Reviews selected code for bugs.
disable-model-invocation: true
duckai:
  label: Find Bugs
  icon: bug
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90090
  scope: selection
  selectionType: code
---
Review the selected code and point out bugs or risky behavior, with suggested fixes.
