---
name: summarize-selection
description: Summarizes the text the user has selected, offered from the selection context menu.
disable-model-invocation: true
duckai:
  label: Summarize
  icon: summarize
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90020
  scope: selection
  selectionType: text, long
  minLength: 500
  maxLength: 1499
---
Summarize the selected text.
