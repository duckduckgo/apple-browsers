---
name: translate-selection
description: Translates the text the user has selected, offered from the selection context menu.
disable-model-invocation: true
duckai:
  label: Translate
  icon: translate
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90030
  scope: selection
  selectionType: word, text, long, question
---
Translate the selected text into {language}.
