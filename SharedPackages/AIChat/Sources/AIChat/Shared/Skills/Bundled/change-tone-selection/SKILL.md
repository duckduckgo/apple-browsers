---
name: change-tone-selection
description: Rewrites text the user is editing in a chosen tone.
disable-model-invocation: true
duckai:
  label: Tone
  icon: tone
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90014
  scope: selection
  selectionType: text, long, question
  editable: true
---
Rewrite the selected text in a {tone} tone. Reply with only the rewritten text. Keep it in the same language as the selected text.
