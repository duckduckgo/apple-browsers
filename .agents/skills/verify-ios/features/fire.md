# Fire button and data clearing

The Fire button deletes tabs and site data. Its sheet offers Delete This Tab, which replaces the current tab with a
blank New Tab Page and clears the data of the sites that tab visited, and Delete All, which closes every tab and
clears all site data except fireproofed sites. On a Duck.ai tab it offers Delete This Chat. Settings > Data Clearing
holds the Fire Button Animation, whether Delete All also deletes Duck.ai chats, Fireproofed Sites, Automatically
Delete Data, and a Delete Tabs and Data button. Fire Mode (Fire Tabs) is not part of this map.

## Sub-features

- `fire-sheet` the sheet's buttons depend on where it opens and how many tabs are open.
- `fire-delete-this-tab` replaces the current tab with a blank New Tab Page and clears cookies and site data for every
  domain that tab visited, in every tab; other domains keep theirs.
- `fire-delete-all` closes every tab, leaves one blank tab and clears all site data except fireproofed sites.
- `fire-slide-to-delete` (iPhone, `slideToDelete`) Delete All is a slider instead of a button.
- `fire-deep-link` `ddgFireButton://`, which the Lock Screen widget and the Control Center control open, deletes
  everything without asking.
- `fire-duckai-tab` on a Duck.ai tab, Fire asks "Delete this chat?" and offers only Delete This Chat.
- `fire-settings` Data Clearing: the Fire Button Animation and "Delete All Includes Duck.ai Chats".
- `fire-fireproof` a fireproofed site keeps its cookies and storage through Fire.
- `fire-auto-clear` Automatically Delete Data clears tabs, site data or chats on app exit or after inactivity.

## How to get to it (user POV)

| Path | iPhone | iPad |
| --- | --- | --- |
| Toolbar Fire | `id=Browser.Toolbar.Button.Fire` (label "Clear Tabs and Data") in the bottom toolbar, while the customizable slot is set to Fire (the default). The landscape single bar keeps the same id. | `label="Fire Solid 24"` in the tab bar (its id is the same, but `steps.ids` uses the label). |
| Address-bar button set to Fire | `id=Browser.OmniBar.Button.Customizable`, once Settings > Appearance assigns Fire to it ([Toolbar](toolbar.md)). | None. |
| Tab switcher | The switcher's toolbar button `label="Close all tabs and clear data"`. It had no id in the iPhone runs. | The same label, with `id=Browser.Toolbar.Button.Fire`. |
| Browsing menu | "Delete Tabs and Data", below the fold: `ios.scroll_to('label="Delete Tabs and Data"')`, then tap it with `nth=0` (the label matches twice). Not on a Duck.ai tab. | The same, in the menu popover. |
| Settings > Data Clearing > Delete Tabs and Data | `id=Settings.Main.DataClearing`, then `id=Settings.DataClearing.Button.ForgetAll`. The sheet's Data Clearing Settings button links back here: `id=Fire.Confirmation.Button.Settings`. | The same ids in the Settings popover, which `scroll_to` can't scroll (Gotchas). |
| Duck.ai tab | The collapsed input's Fire, `label="Clear Tabs and Data"`, no id ([Duck.ai: full-tab chat](duck-ai-tab.md)). | The tab bar Fire. |
| Deep link | `ddgFireButton://`, from the Lock Screen widget or the Control Center control: deletes everything, no sheet. Drive it with `ios.open_link("ddgFireButton://")`. | The same. |
| Keyboard | None. | ⌃⌥⌫ (Help > More Keyboard Shortcuts lists it as Clear Tabs and Data). Not driven: see Not driven. |
| Return to card | The card's Delete Tab: see [Return after inactivity](return-after-inactivity.md). | The same. |

The sheet's buttons all have ids. Use them, not the button text, which copy changes can rename:

| Button | Id | Text today |
| --- | --- | --- |
| Delete This Tab, or Delete This Chat on a Duck.ai tab | `id=Fire.Confirmation.Button.ThisTab` | "Delete This Tab", "Delete This Chat" |
| Delete All | `id=alert.forget-data.confirm` | "Delete All", or "Slide To Delete All" as a slider (`fire-slide-to-delete`) |
| Data Clearing Settings (the gear) | `id=Fire.Confirmation.Button.Settings` | none shown; label "Data Clearing Settings" |
| Close (the ×) | `id=Fire.Confirmation.Button.Close` | none shown |

Which buttons the sheet offers (`fire-sheet`), the same on both devices:

| Opened from | `ThisTab` | `alert.forget-data.confirm` | `Settings` | `Close` | Title |
| --- | --- | --- | --- | --- | --- |
| A web or New Tab Page tab, with one tab open | no | yes | yes | yes | "Delete tab and site data?" |
| A tab with history, with more than one tab open | yes | yes | yes | yes | "Delete tabs and site data?" |
| The tab switcher | no | yes | yes | yes | "Delete tabs and site data?" |
| The browsing menu | as the toolbar | as the toolbar | as the toolbar | as the toolbar | as the toolbar |
| Settings > Data Clearing | no | yes | no | yes | "Delete tabs and site data?" |
| A Duck.ai tab | yes, as Delete This Chat | no | yes | yes | "Delete this chat?" |

The title has no id: read it as static text (type 48) with `ios.find('contains="Delete t"')`. With more than one tab
open and "Delete All Includes Duck.ai Chats" on, it is "Delete tabs, site data, and chats?"; with one tab it stays
"Delete tab and site data?". A tab restored from an old install has no tab history and offers no `ThisTab`.

Data Clearing (`id=Settings.Main.DataClearing`), top to bottom:

- **Fire Button Animation**: a picker button labelled with the current value: Inferno (default), Inferno Classic,
  Whirlpool, Airstream, None.
- **Delete All Includes Duck.ai Chats**: a switch, off by default; only while Duck.ai is on.
- **Fireproofed Sites**: `role=button contains="Fireproofed Sites,"` (label "Fireproofed Sites, <n> sites excluded
  from clearing"). Its screen has "Ask to Fireproof sites on sign-in" (off by default) and the list.
- **Automatically Delete Data**: `id=Settings.DataClearing.Button.AutomaticallyDelete` (label ends ", Off" or ", On").
  Its screen has `id=AutoclearEnabledToggle`; on, it shows Tabs, Cookies and Site Data, Duck.ai Chats, and the timing:
  App Exit Only (default), App Exit, Inactive for 5 Minutes (`id=Settings.AutoClear.Timing.FiveMinutes`), 15 and 30
  Minutes, 1 Hour.
- **Delete Tabs and Data**: `id=Settings.DataClearing.Button.ForgetAll`.

Fireproofing a site: browsing menu > Fireproof This Site (`id=Browser.Menu.FireproofSite`, below the fold), then the
alert's `role=button label="Fireproof"`; the toast reads "<domain> is now Fireproof". On a fireproofed site the item
is Remove Fireproofing (`id=Browser.Menu.RemoveFireproofing`). duckduckgo.com and duck.ai are always fireproofed;
duckduckgo.com and Fire Tabs don't offer the item. "Ask to Fireproof sites on sign-in" adds a "Fireproof <domain> to
stay signed in?" prompt after a sign-in.

Controls with no id, where a proof has to use the text (check it with `ios.find` when copy may have changed):

- The iPhone tab switcher's Fire, `label="Close all tabs and clear data"`, and the iPhone Duck.ai tab's Fire,
  `label="Clear Tabs and Data"`.
- The browsing menu's "Delete Tabs and Data" item, and the fireproof alert's "Fireproof" button.
- In Data Clearing: the Fire Button Animation picker and its values, the "Delete All Includes Duck.ai Chats" switch,
  and the Fireproofed Sites row. In Automatically Delete Data: the Tabs, Cookies and Site Data and Duck.ai Chats
  switches, and every timing row except `id=Settings.AutoClear.Timing.FiveMinutes`.

Fire Mode, its Fire Tabs and the burn when the last one closes are not part of this map. The Fire button in the
[Toolbar](toolbar.md) map covers where the button sits; this map covers what it does.

## Driving it with verify-ios

Preconditions:

- `steps.fresh_start(ios)`: one blank tab, no site data, nothing fireproofed, Automatically Delete Data off.
- Pin `FLAGS = {"slideToDelete": False}` in every proof that taps Delete All. The flag is internal-only, which debug
  builds are, so without the pin iPhone shows the slider and a tap on it does nothing.
- Delete This Tab shows only with two or more tabs open. Prove it on a tab that has loaded a page: a tab with no
  history has no domains to clear.
- Set the starting state with launch profile keys, not the Settings screens: `settings.fireAnimation` (`fireRising`,
  `fireRisingLegacy`, `waterSwirl`, `airstream`, `none`), `settings.autoClear.options` (any of `tabs`, `data`,
  `aiChats`; `[]` is off) and `settings.autoClear.timing` (`termination`, `delay5min`, `delay15min`, `delay30min`,
  `delay60min`), and `debug.autoClearDelaySeconds` (Int > 0), which replaces every inactivity delay with that many
  seconds. No key sets "Delete All Includes Duck.ai Chats", the fireproofed sites, or "Ask to Fireproof sites on
  sign-in": set them in the UI during the proof.
- Fireproofing needs a real domain: it does nothing on `127.0.0.1` or `localhost` (Gotchas). The live runs used
  `https://privacy-test-pages.site/features/local-storage.html`, declared in `LIVE`.

### Steps

- **Delete This Tab.** `examples/t27_fire_delete_this_tab.py`: tab A on `127.0.0.1`, tab C on `localhost`, and the
  current tab B on `127.0.0.1` again. A and C get a cookie (`document.cookie` in `ios.eval`, as setup) and the fixture
  writes localStorage on load. Fire, then `id=Fire.Confirmation.Button.ThisTab`. Then wait for the clearing (Gotchas),
  check the tab count is still 3 and the current tab has no web page, switch to A (`steps.switch_to_tab` with
  `'label="Open \\"verify-ios fixture\\" at 127.0.0.1" nth=0'`) and read its cookie and localStorage: both are gone,
  though its page still shows. C, on `localhost`, keeps both.
- **Delete All.** `steps.fire(ios)`, as in `examples/t7_fire_button.py`: one blank tab remains, and the fixture shows
  `#stored` `empty` when it loads again.
- **Delete All with and without chats.** "Delete All Includes Duck.ai Chats" is off as installed: the sheet reads
  "Delete tabs and site data?" and the `data-clearing` wide event has no `clear_aiChat_history_status`. Turn it on from
  the sheet's Data Clearing Settings, close Settings with `steps.close_settings`, and open Fire again with two tabs:
  the sheet reads "Delete tabs, site data, and chats?" and the wide event's `clear_aiChat_history_status` is
  `SUCCESS`. Neither needs a live Duck.ai chat; proving a chat really went needs one (`LIVE = ["duck.ai"]`).
- **The sheet's buttons.** Open it from the path under test and read which of `ThisTab`, `alert.forget-data.confirm`
  and `Settings` exist. Read the title with `ios.find('contains="Delete t"')` and keep the static text (type 48).
  Close it with `id=Fire.Confirmation.Button.Close` and wait for that id to be hidden before the next tap.
- **Deep link.** With the app running, `ios.open_link("ddgFireButton://")`: no sheet shows, and the tab count drops
  to 1 after the clearing.
- **Data Clearing.** The sheet's `id=Fire.Confirmation.Button.Settings` opens it on both devices without scrolling
  Settings. From Settings, `id=Settings.Main.DataClearing` is below the fold; on iPad see Gotchas. The animation
  picker is `role=button label="<current value>"`; tap it, then the new value. The chats switch is
  `role=switch label="" nth=0`; read it from `role=switch label="Delete All Includes Duck.ai Chats"` (`"0"` or `"1"`).
- **Fireproof, then Delete All.** `examples/t28_fire_fireproof.py`: on the real site, set a cookie and localStorage,
  fireproof it from the browsing menu, open the fixture in a second tab, and Delete All. The site keeps both and the
  fixture's `#stored` reads `empty`. Data Clearing then shows "Fireproofed Sites, 1 site excluded from clearing", and
  its screen lists the domain. The alert's text and the list's domain each match twice: use `nth=0`.
- **Automatically Delete Data.** `examples/t29_fire_auto_clear.py`, with `settings.autoClear.options`
  `["tabs", "data"]`, timing `delay5min` and `debug.autoClearDelaySeconds` 10: `steps.leave_and_return(ios, away=2)`
  changes nothing; `away=15` leaves one blank tab and clears site data (`trigger` `autoClearOnForeground`); and
  `cold=True` (Home, then launch) clears them too (`autoClearOnLaunch`). With timing `termination`, only the cold
  return clears.
- **A Duck.ai tab.** Send a prompt first, so the iPhone input collapses and shows its Fire (`steps.DUCKAI_FIRE`).
  [Duck.ai: full-tab chat](duck-ai-tab.md) and `examples/t12_duckai_delete_chat.py` prove Delete This Chat.

### Telemetry

Call `ios.mark()` just before the tap that confirms.

- Opening the sheet: the iPhone toolbar and the browsing menu on both devices send `mf_bp` and
  `m_forget-all-pressed_browsing_daily` (`browsing_mode`); the iPad tab bar's Fire sends neither. The tab switcher
  sends `mf_tp` and `m_forget-all-pressed_tab-switcher_daily`; Settings sends `m_forget-all-pressed_settings` and its
  `_daily`.
- Delete This Tab: `m_single-tab-burn_executed_count` and `_daily` (`source`, `browsing_mode`), then
  `m_single-tab-data_cleared` when the clearing ends.
- Delete All: `mf` and `m_forget-all-executed_daily`, then `mf_dc` when the clearing ends.
- All names end in `_ios_phone` or `_ios_tablet`. Both also send `fire_animation-completed_count` and `_daily`.
- Wide event `data-clearing`, `SUCCESS` when the clearing ends. Its `ext` has `scope` (`tab`, `all`), `source`
  (`browsing`, `tabSwitcher`, `settings`, `deeplink`, `autoClear`), `trigger` (`manualFire`, `autoClearOnLaunch`,
  `autoClearOnForeground`) and `included_options` (`tabs,data`, plus `aiChats`).

### Live coverage

All runs used iOS 27.2, on iPhone 17 Pro and iPad Pro 11-inch (M5), with `slideToDelete` pinned off.

| Path | iPhone | iPad |
| --- | --- | --- |
| Delete This Tab (t27) | Replaced the tab with a blank one, signed out the other tab on the same domain, kept the other domain's data. Pixels and the wide event with `scope` `tab`. | The same. |
| Delete All (t7) | One blank tab, fixture storage empty, pixels and wide event. | The same. |
| Delete All with "Delete All Includes Duck.ai Chats" off, then on | Off: no chat step in the wide event. On, from the sheet: the title named chats and the chat step succeeded. | The same. |
| Sheet from one tab, two tabs, the tab switcher, the browsing menu, Settings | The buttons and titles in the table above. | The same. |
| Deep link `ddgFireButton://` | No sheet; two tabs became one. | Not run. |
| Data Clearing from the sheet | Opened; the animation picker listed its five values. | Opened; Whirlpool stayed selected, the chats switch turned on, and with two tabs the sheet then read "Delete tabs, site data, and chats?". |
| Automatically Delete Data, App Exit Only | A warm return kept both tabs; a cold one left one blank tab, storage empty, wide event `source` `autoClear`, `trigger` `autoClearOnLaunch`. | The same. |
| Automatically Delete Data, Inactive for 5 Minutes, `debug.autoClearDelaySeconds` 10 (t29) | A 2-second return kept both tabs; a 15-second one left one blank tab and cleared storage (`autoClearOnForeground`); a cold return cleared them too (`autoClearOnLaunch`). | The same. |
| `settings.fireAnimation` `none` | Data Clearing showed None. | Not run. |
| A Duck.ai tab, after one answer | "Delete this chat?" with Delete This Chat and Data Clearing Settings, no Delete All; Close kept the chat. | The same. |
| Fireproof a real site, then Delete All (t28) | privacy-test-pages.site kept its cookie and localStorage; the fixture's was cleared; Data Clearing counted 1 site and listed it. | The same. |
| Fireproof `localhost` | The toast said it was fireproofed, but Delete All cleared its data, and the menu offered Fireproof again. | Not run. |

### Not driven

- **Slide To Delete All.** The driver has no press-and-drag action, and a tap doesn't move the slider.
  `iOS/UITests/Browsing/AppLaunchUITests.swift` drags it with XCUITest coordinates.
- **⌃⌥⌫ on iPad.** `ios.key("ctrl+alt+delete")` never opened the sheet, from a blank tab or a loaded page, with the
  address bar dismissed. In one run the app did send `keyboard-shortcut_used_daily`, so the key can reach the app,
  but no sheet followed. ⌘T works through the same action. Not yet known whether the runner's `delete` or the app
  is at fault.
- **Lock Screen widget and Control Center control.** They open `ddgFireButton://`, which is driven; the widgets
  themselves need the lock screen or Control Center set up by hand.
- **Ask to Fireproof sites on sign-in.** It needs a page the app detects as a sign-in.

## Gotchas

- After a confirm, the Fire animation plays, then `id=Browser.Fire.BurningOverlay` covers the window until the
  clearing ends; every control reads as not hittable. A `visible` wait on a toolbar button passes before the overlay
  appears. Wait with `ios.exists("id=Browser.Fire.BurningOverlay", 5)`, then
  `ios.wait("id=Browser.Fire.BurningOverlay", "hidden", 180)`. A user's tap removes the overlay early.
- After Delete This Tab on iPhone, the new blank tab has the address bar focused and the keyboard up, which covers the
  toolbar: `steps.dismiss_address_bar(ios)` before the tab switcher.
- Delete This Tab clears by domain, without the port: every `127.0.0.1` page shares one domain, so put a tab that
  must keep its data on `localhost`. Its cookies go in every tab, so another tab on the same domain is signed out.
- Fireproofing `127.0.0.1` or `localhost` does nothing: they have no registrable domain. The menu and the "is now
  Fireproof" toast still show. Prove fireproofing on a real domain.
- iPad Settings is a popover that `ios.scroll_to` can't scroll ("not reachable by scrolling"). Open Data Clearing
  from the sheet's `id=Fire.Confirmation.Button.Settings`, or swipe up on `id=Settings.List.Main` and check the row is
  hittable after each swipe: one swipe too many scrolls past it. Data Clearing opened from the sheet has no Done;
  close it with `id=PopoverDismissRegion nth=0` and `at=(0.05, 0.5)`, once per popover.
- The animation picker's current value matches twice while its menu is open (the picker and the item): pick with
  `nth=` after `ios.find`.
- `label="Delete Tabs and Data"` in the browsing menu matches twice; use `nth=0` after `scroll_to`.
- The iPhone tab switcher's Fire had no id in the live runs, while iPad's has `Browser.Toolbar.Button.Fire`; use its
  label.
- `m_forget-all-executed_daily` and `m_single-tab-burn_executed_daily` fire once a day: `fresh_start` clears them,
  but a second burn in one proof logs them `Skipped`. Use the `_count` names where they exist.
