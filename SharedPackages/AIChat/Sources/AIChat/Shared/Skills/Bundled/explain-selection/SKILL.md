---
name: explain-selection
description: Explains selected page text in plain language.
disable-model-invocation: true
duckai:
  label: Explain
  icon: explain
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90018
  scope: selection
  selectionType: text, long, question
  editable: false
---
Explain the selected text in plain language. Clarify rather than condense: define the hard terms, unpack the concepts and reasoning, and say what it means or implies. Don't restate or summarize it.
