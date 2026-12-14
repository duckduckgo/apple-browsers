---
name: explain-code-selection
description: Explains what selected code does.
disable-model-invocation: true
duckai:
  label: Explain Code
  icon: code
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90080
  scope: selection
  selectionType: code
---
Explain what the selected code does, step by step.
