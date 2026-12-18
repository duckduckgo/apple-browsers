---
name: answer-selection
description: Answers a selected question.
disable-model-invocation: true
duckai:
  label: Answer
  icon: answer
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90017
  scope: selection
  selectionType: question
  editable: false
---
Answer the selected question.
