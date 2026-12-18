---
name: key-points-selection
description: Lists the key points of a long selected passage.
disable-model-invocation: true
duckai:
  label: Key Points
  icon: keypoints
  # order 90000+ band, see ask-about-page/SKILL.md for why it's kept clear of the page-group orders.
  order: 90050
  scope: selection
  selectionType: long
  minLength: 1500
  editable: false
---
List the key points of the selected text.
