---
name: shorten-selection
description: Rewrites text the user is editing to be shorter.
disable-model-invocation: true
duckai:
  label: Shorten
  icon: shorten
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90012
  scope: selection
  selectionType: text, long
  minLength: 150
  editable: true
---
Rewrite the selected text to be shorter, keeping its meaning. Reply with only the rewritten text. Keep it in the same language as the selected text.
