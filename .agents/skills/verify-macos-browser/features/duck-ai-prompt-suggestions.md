# Duck.ai: prompt suggestion chips

Under the Duck.ai input, a row of four suggestion chips offers a ready prompt for what the user is about to do: one
set while an image is attached, one while a file is attached, one while Create Image is on. A click fills the input
(and selects the bracketed part of a Create Image template); the chips go while there is text and return when the
input is empty. They show in the address bar's Duck.ai mode, in the Prompt Bar and in the New Tab Page's omnibar,
until the user has had enough chats (see `prompt-suggestions-latch`).

## Sub-features

- `prompt-suggestions-image`: with only images attached and the input empty, four chips show: "Remove the background",
  "Clean up image", "Describe this image", "Turn into a sketch".
- `prompt-suggestions-file`: with only files attached (a PDF), four chips show: "Summarize this file", "List the key
  points", "Translate this file", "Find action items".
- `prompt-suggestions-create-image`: with Create Image on and nothing attached, four chips show: "Make a birthday
  card", "Design a sticker", "Create a comic", "Design your space".
- `prompt-suggestions-mixed`: an image with a file, or Create Image with an attachment, shows no chips.
- `prompt-suggestions-typing`: typing hides the chips; clearing the input shows them again.
- `prompt-suggestions-click`: a chip click fills the input with its text. A Create Image chip also selects its
  bracketed part, so typing replaces it.
- `prompt-suggestions-ntp`: the New Tab Page's omnibar shows the same chips, drawn by the page.
- `prompt-suggestions-latch`: once the user has enough chats the chips stop for good.

## How to get to it (user POV)

Flag `aiChatPromptSuggestions` gates all of it (source: `macOS/DuckDuckGo/AIChat/AIChatPromptSuggestions*.swift`,
`AIChatOmnibarContainerViewController.swift`). Debug builds have it on unless remote configuration turns it off.

- Entry points, for every sub-feature but `prompt-suggestions-ntp` and `prompt-suggestions-latch`:
  - Address bar Duck.ai mode: `cmd+t`, then `shift+return` (Search / Duck.ai toggle,
    `AddressBarButtonsViewController.searchModeToggleControl`). The input panel opens under the bar.
  - Prompt Bar: a floating launcher; its shortcut and menu-bar icon are off by default (see
    [full tab](./duck-ai-tab.md)). Not driven.
  - New Tab Page omnibar: the page's own Duck.ai toggle. See `prompt-suggestions-ntp`.
- `prompt-suggestions-image` and `prompt-suggestions-file`: the paperclip button (AX image `Attach 16`, no id) →
  menu item `attachMenuImageOrFileClicked` ("Add Images or PDFs") → file picker (`open-panel`).
- `prompt-suggestions-create-image`: Tools button (AX image `Options 16`) → `toolsMenuCreateImageClicked`
  ("Create Image"). The "Create Image" pill with an × shows while it is on.
- `prompt-suggestions-mixed`: attach both kinds, or attach with Create Image on.
- `prompt-suggestions-typing`, `prompt-suggestions-click`: in the input
  (`AIChatOmnibarTextContainerViewController.textView`), after one of the above. Each chip is an AXButton whose
  description is its label, with a static text of the same label inside.
- `prompt-suggestions-ntp`: New Tab Page, omnibar in Duck.ai mode, same attach and Tools controls (web content).
- `prompt-suggestions-latch`: on `main`, one latch: the chips stop at 5 chats and stay off (`aiChatPromptSuggestionsHidden`
  in UserDefaults). PR #9042 makes it per set: a set latches once it has been seen with 5+ chats. Debug menu "AI Chat"
  → "Reset Prompt Suggestions Chat Limit" clears it.

## Driving it

Preconditions:

- `FLAGS = {"aiChatPromptSuggestions": True}`.
- `AUTOMATION = True` for `navigate()` when the proof needs the fixture's image.
- A wiped VM has 0 chats, so the chips show with no seeding.
- An image on the VM's disk: the fixture's `download image link` saves `verify-<token>.png` to `~/Downloads`.

Per sub-feature:

- `prompt-suggestions-image`: `navigate(fixture_url(token))`, click `download image link`, `cmd+t`, `shift+return`,
  click `Attach 16`, click `attachMenuImageOrFileClicked`, then in the picker `cmd+shift+g`, type
  `~/Downloads/verify-<token>.png`, `return` (go), `return` (Open). Proof: the four AXButtons above, and none
  before attaching. Proved by `examples/t8_duckai_prompt_suggestions.py`.
- `prompt-suggestions-click`: click a chip with `nth=0` (the button, not its label). Proof: the text view's value is
  the chip's text and the chips are gone. For a Create Image chip, read the selection from a screenshot: AX doesn't
  expose it. Proved by `t8`.
- `prompt-suggestions-typing`: after a fill, `cmd+a`, `delete`. Proof: the chips return. Proved by `t8`.
- `prompt-suggestions-create-image`: remove the attachment (click `Remove`, `nth=0`), Tools → Create Image. Proof:
  the four create chips. Proved by `t8`.
- `prompt-suggestions-file`, `prompt-suggestions-mixed`: not driven yet: they need a PDF on the VM's disk (the fixture
  has none).
- `prompt-suggestions-ntp`, Prompt Bar: not driven. The NTP chips are web content, and no proof has read them.
- `prompt-suggestions-latch`: needs 5+ chats, made from the UI: send a short prompt ("hi"), New Chat, repeat; a chat is
  stored only once it has a message. The chat database is encrypted (SQLCipher) and the storage debug server has no
  write route, so chats can't be seeded. The first prompt in a wiped container shows "Continue" inside the Duck.ai
  page (web content: AXWebArea > AXButton "Continue"); the native terms record is UserDefaults
  `aichat.hasAcceptedTermsAndConditions` (`DuckAiTermsOfServiceStore`). Whether presetting it skips the page's prompt is
  unverified. On 2026-12-09 the user accepted the terms by hand in vm-2, because auto mode refused to let the agent.
  After the latch, reset it from the Debug menu and check the chips return.
- Target a VM with `--target vm-2` style names: another run may hold one.

No XCUITest covers the chips.

## Gotchas

- The attach and Tools buttons have no AX id: use `Attach 16` and `Options 16` (the icons' descriptions). The menu
  items do have ids.
- Chips and their labels both match a text query: use `nth=0` for the AXButton, or count lines that start with `AXButton`.
- The file picker is a sheet (`open-panel`): `cmd+shift+g` and a typed path is the reliable way in.
- Typing with no focus is refused ("NOT FOCUSED"): click the input after the chips hide.
- A Create Image template's selection isn't in AX: prove it from a screenshot.
- Debug menu title in source is "AI Chat", not "Duck.ai".
- Chip labels are English `UserText` strings: run with `-AppleLanguages (en)`.
