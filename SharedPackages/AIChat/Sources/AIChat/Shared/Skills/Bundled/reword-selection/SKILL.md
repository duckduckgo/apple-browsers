---
name: reword-selection
description: Suggests better alternatives for a word the user is editing.
disable-model-invocation: true
duckai:
  label: Reword
  icon: word
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90015
  scope: selection
  selectionType: word
  editable: true
---
Suggest a few better alternatives for the selected word, each with a short note on when to use it. Suggest them in the same language as the selected word.
