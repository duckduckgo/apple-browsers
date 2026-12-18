---
name: add-comments-selection
description: Adds explanatory comments to code the user is editing.
disable-model-invocation: true
duckai:
  label: Add Comments
  icon: comment
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90016
  scope: selection
  selectionType: code
  editable: true
---
Rewrite the selected code with clear comments added. Keep the code itself unchanged.
