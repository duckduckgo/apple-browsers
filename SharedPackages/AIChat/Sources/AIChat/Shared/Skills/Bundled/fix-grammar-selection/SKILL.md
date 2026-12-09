---
name: fix-grammar-selection
description: Fixes the spelling and grammar of text the user is editing.
disable-model-invocation: true
duckai:
  label: Fix Grammar
  icon: grammar
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90011
  scope: selection
  selectionType: word, text, long, question
  editable: true
---
Fix the spelling and grammar of the selected text. Reply with only the corrected text. Keep it in the same language as the selected text.
