"""Shared DuckDuckGo app steps for proofs: each one is a user action with the app's quirks handled once.

Every step uses only generic actions and the ids documented in ../../features/. Keep it that way: when the app gets
an XCUITest target, these port to Swift mechanically, from the feature map, not from this code.

A step that looks for something and doesn't find it raises with runner code NOT_FOUND (TIMEOUT when it waited), like
the driver does, so `prove --base` can take that miss for the base build's expected failure inside `on_base("fail")`.
"""
import ast
import hashlib
import json
import os
import re
import shlex
import time
import urllib.parse

from . import env
from .device import flat_profile
from .env import Failed
from .vt import note_gap, vtrace

IDS = {
    "iphone": dict(dismiss="id=UnifiedToggleInput.Button.Dismiss", fire="id=Browser.Toolbar.Button.Fire",
                   aichat="id=Browser.OmniBar.Button.AIChat"),
    # iPad: the Fire button has no accessibility id; its label is the icon asset name.
    "ipad": dict(dismiss="id=Browser.OmniBar.Button.Dismiss", fire='label="Fire Solid 24"',
                 aichat="id=Browser.TabsBar.AIChatMenuButton"),
}
# The tab switcher ships in two layouts that alternate between runs.
NEW_TAB = ['role=button label="New Tab"', 'label="Add 24"']
DONE = ["id=TabSwitcher.Button.Done", 'role=button label="Done"']
SETTINGS_DONE = "id=Settings.Button.Done"
FIXTURE_TAB = 'label="Open \\"verify-ios fixture\\" at 127.0.0.1" nth=0'


def ids(ios):
    return IDS[ios.device]


def tap_first_present(ios, locators, timeout=1.5):
    """Tap whichever of several alternative controls exists (for UI that ships in more than one layout)."""
    for loc in locators:
        if ios.exists(loc, timeout):
            return ios.tap(loc)
    raise Failed(f"none of {locators} present", runner=dict(code="NOT_FOUND"))


# ---------------------------------------------------------------- session and pages
# The launch profile keys each onboarding start sets. The restore prompt shows only to returning users.
ONBOARDING = {
    "newUser": {"debug.onboarding.userType": "newUser", "debug.onboarding.forceRestorePromptEligible": False},
    "returningUser": {"debug.onboarding.userType": "returningUser", "debug.onboarding.forceRestorePromptEligible": False},
    "returningUserRestore": {"debug.onboarding.userType": "returningUser",
                             "debug.onboarding.forceRestorePromptEligible": True},
}
# Only fresh_start sets these: check rejects them in a proof's PROFILE.
ONBOARDING_KEYS = frozenset(k for start in ONBOARDING.values() for k in start)
# What each onboarding start shows first, once the intro's typing animation has finished: the button's key in the
# app's Localizable table, so the locator follows the proof's LANGUAGE. Use onboarding_intro() for the locator.
ONBOARDING_INTRO = {"newUser": "onboarding.intro.cta", "returningUser": "onboarding.intro.cta.skip",
                    "returningUserRestore": "onboarding.restore.prompt.restore.cta"}
CATALOG = "iOS/DuckDuckGo/UserInterfaceResources/Localizable.xcstrings"


def app_string(key, language="en"):
    """The app's text for a Localizable `key` in `language`: from the built app's compiled strings when there is one,
    else from this checkout's String Catalog. Falls back to English when the language has no translation."""
    catalog = None
    for lang in dict.fromkeys([language, language.split("-")[0], "en"]):
        path = f"{env.APP}/{lang}.lproj/Localizable.strings"
        if os.path.exists(path):
            p = env.run(["plutil", "-convert", "json", "-o", "-", path])
            strings = json.loads(p.stdout) if p.returncode == 0 else {}
            if key in strings:
                return strings[key]
        if catalog is None:
            path = f"{env.ROOT}/{CATALOG}"
            catalog = {}
            if os.path.exists(path):
                with open(path, encoding="utf-8") as f:
                    catalog = json.load(f).get("strings", {})
        unit = catalog.get(key, {}).get("localizations", {}).get(lang, {}).get("stringUnit", {})
        if unit.get("value"):
            return unit["value"]
        if lang == "en" and key in catalog and "en" not in catalog[key].get("localizations", {}):
            return key
    raise Failed(f"no app string {key!r} for language {language!r}")


def onboarding_intro(ios, start):
    """Locator for the first button of an onboarding start's intro, in the proof's language. `role=button` because
    each button also exposes a static text with the same label: a bare label can match both after a relaunch."""
    return "role=button label=" + shlex.quote(app_string(ONBOARDING_INTRO[start], ios.language["language"]))


def fresh_start(ios, onboarding=None, install_statistics=False):
    """Known state: reinstalled app, onboarding skipped, pinned flags, default capture conditions (light, default text
    size, portrait, live status bar), one blank tab (or the proof's PROFILE), address bar not focused.
    (A fresh tab sometimes opens with the bar focused and sometimes not; this always leaves it unfocused.)

    `onboarding` ("newUser", "returningUser", "returningUserRestore") starts on the onboarding intro instead, as that
    kind of user; the step adds the ONBOARDING keys to PROFILE and returns once the intro shows. See onboarding.md.

    `install_statistics=True` starts the install with an ATB, as an existing user's has: features that split new from
    existing users by install statistics then see an existing user. Without it every fresh start is a new install."""
    if onboarding is not None and onboarding not in ONBOARDING:
        raise ValueError(f"fresh_start: onboarding must be one of {sorted(ONBOARDING)} or None, not {onboarding!r}")
    for key in ONBOARDING_KEYS:   # an earlier fresh_start's choice; check rejects them in PROFILE
        ios.profile.pop(key, None)
    if onboarding:
        flat = flat_profile(ios.profile)
        if "onboardingCompleted" in flat:
            raise ValueError(f"fresh_start(onboarding={onboarding!r}) shows onboarding: take onboardingCompleted out "
                             "of PROFILE")
        if onboarding == "returningUserRestore" and flat.get("debug.onboarding.flowType") == "duckAI":
            raise ValueError("the Duck.ai onboarding flow never shows the restore prompt: use onboarding="
                             "\"returningUser\" with debug.onboarding.flowType duckAI")
    ios.profile.update(ONBOARDING.get(onboarding, {}))
    ios.reset(onboarding=bool(onboarding), install_statistics=install_statistics)
    ios.default_capture_conditions()
    if onboarding:
        ios.wait(onboarding_intro(ios, onboarding), "visible", 30)
        return
    dismiss_address_bar(ios)
    ios.expect_keyboard(shown=False)


def serve(name, body):
    """Serve `body` (a dict as JSON, or str/bytes) on the fixture server and return its URL, which the simulator reaches.

    Setup, not a user action: call it at the top of the proof file to build PROFILE, e.g.
    `PROFILE = {"internalUser": True, "privacyConfigURL": steps.serve("config.json", config)}`. The file sits under a
    folder named by its content, so two proofs serving different files under one name never collide."""
    if os.path.basename(name) != name or name in (".", ".."):
        raise ValueError(f"serve: name must be a plain file name, not {name!r}")
    data = json.dumps(body, indent=1).encode() if isinstance(body, dict) else body.encode() if isinstance(body, str) else body
    folder = os.path.join(env.served_dir(), hashlib.sha256(data).hexdigest()[:16])
    path = os.path.join(folder, name)
    if not os.path.exists(path):   # same content, same path: never rewrite a file the server may be reading
        os.makedirs(folder, exist_ok=True)
        tmp = f"{path}.{os.getpid()}.tmp"
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, path)
    return f"http://127.0.0.1:{env.fixture_port()}/served/{os.path.basename(folder)}/{urllib.parse.quote(name)}"


def embedded_privacy_config():
    """The privacy configuration this checkout's app embeds, as a dict: a complete base to change a few features in
    and serve as privacyConfigURL."""
    config = "iOS/LocalPackages/BrowserPrivacy/Sources/EmbeddedPrivacyConfiguration/ios-config.json"
    with open(os.path.join(env.ROOT, config)) as f:
        return json.load(f)


def open_url(ios, url, wait_for=None):
    """Type `url` into the address bar and submit (the user path), then wait until the tab shows that URL and it
    differs from what the tab showed before. Opening the URL the tab already shows can't be told apart: avoid it."""
    before = ios.page_url()
    ios.tap("id=searchEntry")
    ios.type("id=searchEntry", url, submit=True)
    want = url.split("://", 1)[-1].rstrip("/")
    ios.eventually(f"tab loaded {url}", lambda: (ios.page_url() or "") != (before or "") and want in (ios.page_url() or ""), 15)
    if wait_for:   # page text reaches the accessibility tree a moment after the URL changes
        ios.wait(wait_for, "exists", 10)


def open_fixture(ios, token):
    """Load the skill's fixture page with `token` through the address bar, and wait until its text is readable."""
    open_url(ios, ios.fixture_url(token), wait_for=f'contains="{token}"')


def dismiss_address_bar(ios):
    """Leave address-bar editing if it is active (a new tab may open with it focused; on iPhone the keyboard then
    covers the toolbar). Does nothing when the bar isn't being edited."""
    if ios.exists(ids(ios)["dismiss"], 3):
        ios.tap(ids(ios)["dismiss"])


# ---------------------------------------------------------------- tabs
def tab_count(ios):
    """The number on the tab-switcher button: the numeric label right after it in the native tree (the button's own
    child). Raises if the button or its number isn't there, rather than guessing."""
    lines = ios.snapshot().get("tree", "").splitlines()
    for i, line in enumerate(lines):
        if "Browser.Toolbar.Button.TabSwitcher" in line:
            for nxt in lines[i + 1:i + 4]:
                label = nxt.split("label=")[1].split(" value=")[0].strip("'\"") if "label=" in nxt else ""
                if label.isdigit():
                    return int(label)
            raise Failed("tab-switcher button found, but no tab-count label right after it in the tree",
                         runner=dict(code="NOT_FOUND"))
    raise Failed("no tab-switcher button (Browser.Toolbar.Button.TabSwitcher) in the tree", runner=dict(code="NOT_FOUND"))


def expect_tab_count(ios, n, timeout=8):
    return ios.eventually(f"tab count is {n}", lambda: tab_count(ios) == n and n, timeout)


def new_tab(ios):
    """Open a new tab the way a user does: cmd+t on iPad (hardware keyboard), tab switcher → New Tab on iPhone."""
    if ios.device == "ipad":
        return ios.key("cmd+t")
    ios.tap("id=Browser.Toolbar.Button.TabSwitcher")
    return tap_first_present(ios, NEW_TAB)


def switch_to_tab(ios, tab_locator=FIXTURE_TAB):
    """iPad: tap the tab in the tab bar. iPhone: open the tab switcher and tap the tab."""
    if ios.device == "iphone":
        ios.tap("id=Browser.Toolbar.Button.TabSwitcher")
    return ios.tap(tab_locator)


def close_current_new_tab(ios):
    """Close the blank tab: the tab bar's close button on iPad; the switcher's close control, then Done, on iPhone."""
    if ios.device == "ipad":
        return tap_first_present(ios, ['label="Close tab"', 'label="Close Tab"'])
    ios.tap("id=Browser.Toolbar.Button.TabSwitcher")
    r = tap_first_present(ios, ['label="Close Tab"', 'label="Close tab"', 'label="Close \\"New Tab\\""'])
    tap_first_present(ios, DONE)
    return r


# ---------------------------------------------------------------- simulator settings (each registers its undo)
def _simctl(ios, *args):
    """A simulator setting; failing is setup trouble (INCONCLUSIVE), not the behavior under proof."""
    p = env.run(["xcrun", "simctl", *args])
    if p.returncode:
        raise env.SetupFailed(f"simctl {' '.join(args)} failed", stderr=p.stderr.strip())


def reset_location_permission(ios):
    """Forget the app's iOS location grant (back to "not determined"), and again after the proof."""
    system_permission(ios, "location")


def system_permission(ios, service, action="reset"):
    """Set the app's iOS grant for `service` (location, camera, microphone): "reset" (not determined), "grant" or
    "revoke". It's reset again after the proof. A reinstall forgets grants and revokes, so set those after fresh_start
    and then call `ios.launch()`: iOS ends the app when a grant changes."""
    ios.on_cleanup(f"reset the app's iOS {service} permission",
                   lambda: _simctl(ios, "privacy", ios.d.udid, "reset", service, env.BUNDLE))
    _simctl(ios, "privacy", ios.d.udid, action, service, env.BUNDLE)


def set_simulated_location(ios, lat, lon):
    """Give the simulator a location fix; cleared again after the proof (the undo is registered first)."""
    ios.on_cleanup("clear the simulated location", lambda: _simctl(ios, "location", ios.d.udid, "clear"))
    _simctl(ios, "location", ios.d.udid, "set", f"{lat},{lon}")


def reload(ios):
    """Reload the page with the address bar's reload button: `Browser.OmniBar.Button.Refresh` on iPhone,
    `Browser.OmniBar.Button.RefreshExternal` on iPad. On the fixture, prove the reload with `#status`: tap
    "change status" before, and it reads `idle` again after."""
    tap_first_present(ios, ["id=Browser.OmniBar.Button.Refresh", "id=Browser.OmniBar.Button.RefreshExternal"])


def open_site_permissions(ios):
    """Browsing menu, then Site Permissions: the sheet for the current site. The item shows only on a web page."""
    ios.tap(BROWSING_MENU[ios.device])
    ios.scroll_to("id=BrowsingMenu.SitePermissions")
    ios.tap("id=BrowsingMenu.SitePermissions")
    ios.wait("id=SitePermissions.Sheet.Title", "visible", 10)


def open_site_permission_settings(ios):
    """Settings, then Site Permissions: the global defaults and the list of sites with a saved choice."""
    open_settings(ios)
    ios.scroll_to("id=Settings.SitePermissions")
    ios.tap("id=Settings.SitePermissions")
    ios.wait("id=Settings.SitePermissions.Global.camera", "visible", 10)


def choose_permission(ios, row, option):
    """Pick `option` ("Always Allow", "Never Allow", "Ask Each Time") in a permission row's menu: a sheet row
    (`id=SitePermissions.Sheet.Camera`) or a Settings row (`id=Settings.SitePermissions.Global.camera`). Settings rows
    take taps only on their trailing value, so the tap lands there."""
    ios.tap(row, at=(0.85, 0.5))
    ios.tap(f'role=button label="{option}"')
    ios.eventually(f"{row} reads {option}", lambda: ios.get(row) == option)


def deliver_location(ios, lat, lon, done, timeout=15):
    """Keep a location fix coming until `done()` is true. The simulator sends a fix only when its location moves, and a
    page asks for a fresh one, so a fix set before the request never reaches it: move the location by a hair each
    second. Call `set_simulated_location` first, which registers the undo. Returns `done()`."""
    end, step = time.time() + timeout, 0
    while not done() and time.time() < end:
        step += 1
        _simctl(ios, "location", ios.d.udid, "set", f"{lat + (step % 2) * 0.00001},{lon}")
        time.sleep(1)
    return done()


# ---------------------------------------------------------------- leaving and returning
def leave_and_return(ios, away, cold=False, link=None):
    """Leave the app with Home, stay away `away` seconds, then come back: from the background (warm), with a new
    launch (cold), or through `link`, a URL opened from outside the app (warm). Home first either way: the app records
    when it was left only on its background transition, so a relaunch alone measures nothing. Ends with the browser's
    address bar present."""
    assert not (cold and link), "a link that launches the app would skip the proof's launch arguments"
    ios.home()
    if cold:
        time.sleep(away)
        ios.launch()
    elif link:
        ios.open_link(link, after=away)
        # Until iOS hands the link over, the app is still in the background and every read is refused.
        ios.eventually("the link brought the app back", lambda: ios.exists("id=searchEntry"), 20)
        return
    else:
        ios.activate(after=away)
    ios.wait("id=searchEntry", "exists", 20)


# ---------------------------------------------------------------- fire button
def fire(ios):
    """Press the Fire button and confirm "Delete All": closes all tabs and clears site data."""
    ios.tap(ids(ios)["fire"])
    ios.shot("fire-sheet")
    ios.tap("id=alert.forget-data.confirm")
    ios.wait("id=searchEntry", "exists", 15)


# ---------------------------------------------------------------- Duck.ai
def open_duckai_new_chat(ios):
    """Open Duck.ai from its in-app entry point and start a new chat. Needs the live duck.ai service."""
    ios.tap(ids(ios)["aichat"])
    ios.tap('label="New Chat"')
    # The first duck.ai load on a fresh iPad simulator sometimes fails with "Could not connect to the server"; a
    # reload loads it. Reload once and say so, so a run that needed it is visible in the report. The URL already
    # reads duck.ai while that first load is in flight, so "loaded" means the chat input is on screen.
    if ios.eventually("duck.ai loaded or failed to load", lambda: _duckai_load_state(ios), 20) == "failed":
        ios.note("duck.ai failed its first load (Could not connect to the server); reloaded once")
        tap_first_present(ios, ["id=Browser.OmniBar.Button.RefreshExternal", "id=Browser.OmniBar.Button.Refresh"])
        ios.eventually("duck.ai loaded after the reload", lambda: _duckai_load_state(ios) == "loaded", 20)
    ios.expect_url_contains("duck.ai", 15)


DUCKAI_LOAD_ERROR = 'label="Could not connect to the server."'
# Duck.ai's chat input: iPhone shows the app's native composer, iPad the page's own input box.
DUCKAI_INPUT = ["id=AIChat.Toolbar.Button.Submit", 'label="Ask anything privately" nth=0']


def _duckai_load_state(ios):
    if ios.exists(DUCKAI_LOAD_ERROR, 0.2):
        return "failed"
    return "loaded" if any(ios.exists(loc, 0.2) for loc in DUCKAI_INPUT) else None


def send_duckai_prompt(ios, prompt):
    """iPhone uses the app's native input; iPad uses Duck.ai's own web input."""
    if ios.device == "iphone":
        ios.wait("id=AIChat.Toolbar.Button.Submit", "exists", 15)
        ios.type("-", prompt)
        ios.wait("id=AIChat.Toolbar.Button.Submit", "enabled", 5)
        return ios.tap("id=AIChat.Toolbar.Button.Submit")
    # The box isn't focused in a chat opened in a second tab, and typing into it then changes nothing: tap it first.
    # The submit button is "Ask" until the user has accepted the terms (their first prompt), "Send" after.
    box = 'label="Ask anything privately" nth=0'
    ios.wait(box, "exists", 15)
    ios.tap(box)
    ios.type("-", prompt)
    submit = ios.eventually("Duck.ai submit enabled", lambda: next(
        (loc for loc in DUCKAI_SUBMIT if any(m.get("enabled") for m in ios.find(loc))), None), 5)
    return ios.tap(submit)


def read_duckai_answer(ios, timeout=90, settle=2.0):
    """The last assistant answer, once streaming has stopped (text unchanged for `settle` seconds).

    Relies on Duck.ai's front end labelling each answer "Duck.ai said" (its own page text, not ours): if that wording
    changes this fails loudly, never passes. Polls quietly; the settled answer is logged to the transcript."""
    js = 'var b=document.body.innerText; var i=b.lastIndexOf("Duck.ai said"); return {t: i<0?"":b.slice(i+12).trim().slice(0,300)}'
    prev, since, last = None, None, ""
    end = time.time() + timeout
    while time.time() < end:
        res = ios.d.web.eval(js) or {}
        last = res.get("t", "") if isinstance(res, dict) else ""
        if last and last == prev and "Generating" not in last:
            since = since or time.time()
            if time.time() - since >= settle:
                return ios._log("duck.ai answer", [], lambda: last)
        else:
            since = None
        prev = last
        time.sleep(0.5)
    raise Failed(f"Duck.ai answer did not settle within {timeout}s", last=last, runner=dict(code="TIMEOUT"))


# ---------------------------------------------------------------- Duck.ai: chat ids, history, deletion, storage
DUCKAI_SUBMIT = ['role=button label="Ask"', 'role=button label="Send"']
# The Fire button on a Duck.ai tab: iPhone has no id there, only this label; iPad keeps its toolbar id.
DUCKAI_FIRE = {"iphone": 'label="Clear Tabs and Data"', "ipad": "id=Browser.Toolbar.Button.Fire"}


def duckai_chat_id(ios, timeout=30):
    """The open chat's id: Duck.ai adds `chatID=<id>` to the tab's URL once the first prompt is sent."""
    url = ios.eventually("chat id in the URL", lambda: "chatID=" in (ios.page_url() or "") and ios.page_url(), timeout)
    return url.split("chatID=", 1)[1].split("&", 1)[0]


def new_duckai_chat_tab(ios):
    """Start another chat in a new tab, from a Duck.ai tab. iPhone: the chat header's New menu, then Chat (the
    address-bar Duck.ai button isn't on a Duck.ai tab). iPad: the tab bar's Duck.ai menu, then New Chat."""
    if ios.device == "iphone":
        ios.tap('label="New"')
        ios.tap('label="Chat"')
    else:
        ios.tap(ids(ios)["aichat"])
        ios.tap('label="New Chat"')
    ios.eventually("a new chat without a chat id", lambda: _is_empty_duckai_chat(ios.page_url() or ""), 15)


def duckai_history(ios):
    """Open chat history from a Duck.ai tab and return the chat titles it lists, newest first.
    iPhone: the native Chats sheet (chat header button "Recent chats"); rows have no ids, and each title follows its
    `Chat-24` icon in the tree; closed again with Close. iPad: Duck.ai's own web sidebar ("Show sidebar"); rows are
    the buttons between "Search chats" and "Settings & More"; left open (it covers the input, not the toolbar)."""
    if ios.device == "iphone":
        ios.tap('label="Recent chats"')
        ios.wait("id=Chats", "exists", 10)
        lines = ios.snapshot().get("tree", "").splitlines()
        titles = [_label(nxt) for line, nxt in zip(lines, lines[1:]) if "id='Chat-24'" in line]
        ios.tap('label="Close"')
        ios.wait("id=Chats", "hidden", 10)
    else:
        if not ios.exists('label="Search chats"', 1):
            ios.tap('label="Show sidebar"')
        ios.wait('label="Search chats"', "exists", 10)
        lines = ios.snapshot().get("tree", "").splitlines()
        start = next(i for i, line in enumerate(lines) if "label='Search chats'" in line)
        titles = []
        for line in lines[start + 1:]:
            if "label='Settings & More'" in line:
                break
            if line.strip().startswith("9 "):   # element type 9 is a button
                titles.append(_label(line))
    return ios._log("duck.ai history", [], lambda: titles)


def _is_empty_duckai_chat(url):
    return "duck.ai" in url and "chatID=" not in url


# Device.snapshot writes `label={label!r}`, so read the label back as the Python literal repr wrote: a title with an
# apostrophe comes out double-quoted (label="Mango's chat").
_LABEL = re.compile(r""" label=('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")""")


def _label(tree_line):
    m = _LABEL.search(tree_line)
    return ast.literal_eval(m.group(1)) if m else ""


def delete_current_duckai_chat(ios, timeout=180):
    """The Fire button on a Duck.ai tab offers only "Delete This Chat" (`Fire.Confirmation.Button.ThisTab`). It deletes
    that chat whatever the Data Clearing settings say, and the tab reloads an empty chat.
    Until the whole clear finishes, the app covers its window with an invisible overlay that takes the next tap (a
    user's tap just removes it), so every control reads as not hittable. That can last minutes on a loaded Mac: wait
    for the Fire button to be hittable again instead of tapping through it."""
    ios.tap(DUCKAI_FIRE[ios.device])
    ios.wait("id=Fire.Confirmation.Button.ThisTab", "visible", 10)
    ios.shot("fire-sheet")
    ios.tap("id=Fire.Confirmation.Button.ThisTab")
    ios.eventually("tab shows an empty chat", lambda: _is_empty_duckai_chat(ios.page_url() or ""), 15)
    ios.wait(DUCKAI_FIRE[ios.device], "visible", timeout)


DUCKAI_STORAGE_JS = """
const needles = %s, hits = {};
const look = (where, text) => { for (const n of needles) if (text && text.includes(n)) (hits[where] = hits[where] || []).push(n); };
const req = (r) => new Promise((ok, no) => { r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); });
for (const k of Object.keys(localStorage)) look('localStorage:' + k, localStorage.getItem(k));
for (const info of await indexedDB.databases()) {
  const db = await req(indexedDB.open(info.name));
  for (const s of Array.from(db.objectStoreNames)) {
    const keys = await req(db.transaction(s).objectStore(s).getAllKeys());
    const rows = await req(db.transaction(s).objectStore(s).getAll());
    look('indexedDB:' + info.name + '/' + s, JSON.stringify(keys) + JSON.stringify(rows));
  }
  db.close();
}
const ns = navigator.duckduckgo.createMessageBridge('duckAiNativeStorage');
const chats = (await ns.request('getAllChats', {})).chats || [];
look('native:chats', JSON.stringify(chats));
look('native:files', JSON.stringify(await ns.request('listFiles', {})));
const entries = (await ns.request('getAllEntries', {})).entries || {};
const tombstones = entries.locallyDeletedChatIds || [];
delete entries.locallyDeletedChatIds;
look('native:entries', JSON.stringify(entries));
return {chats: chats.map(c => ({id: c.chatId, title: c.title || ''})), tombstones, hits};
"""


def duckai_storage(ios, needles):
    """Read Duck.ai's storage from a duck.ai page: the chats in native storage (id, title), the
    `locallyDeletedChatIds` tombstones, and where any of `needles` (chat ids, prompt text) appears: localStorage, every
    IndexedDB store, and native storage's chats, files and entries (tombstones left out). Native storage is read
    through the page bridge Duck.ai itself uses (`duckAiNativeStorage`), so the tab must show duck.ai."""
    return ios.eval(DUCKAI_STORAGE_JS % json.dumps(list(needles)))


# ---------------------------------------------------------------- Duck.ai contextual chat (features/duck-ai-contextual.md)

# Flags every contextual proof pins: the feature is off by default, the iPad entry is the tabs-bar menu button and the
# chat docks beside the page, iPhone uses the floating native input with Fire beside it (`aiChatTabHandoffImprovements`,
# which CONTEXTUAL_IDS["iphone"]["fire"] relies on), and page attachment is manual (the default).
# Proofs copy it (`FLAGS = {**steps.CONTEXTUAL_FLAGS}`) so an override never leaks into another proof in the same run.
CONTEXTUAL_FLAGS = {"contextualDuckAIMode": True, "aiChatChromeMenuButtonIPad": True,
                    "ipadAIChatContextSidebar": True, "aiChatContextualUnifiedToggleInput": True,
                    "aiChatContextualFloatingInput": True, "aiChatTabHandoffImprovements": True,
                    "aiChatAutoAttachContextByDefault": False}
CONTEXTUAL_INPUT = "role=textview id=searchEntry"   # shares `searchEntry` with the address bar (a search field)
CONTEXTUAL_IDS = {
    # iPhone: the sheet's Fire sits beside the collapsed input and shares its label with the toolbar Fire button, which
    # stays in the tree under the sheet (not hittable) and is listed second.
    "iphone": dict(fire='label="Clear Tabs and Data" nth=0', expand='label="Open In 24"'),
    "ipad": dict(fire='label="Fire 24"', expand='label="Expand 24"'),
}
_TREE_LINE = re.compile(r"^\s*(\d+) id=.*? label=(['\"])(.*?)\2 value=")


def open_contextual_chat(ios):
    """On a web page with no chat yet: the Duck.ai entry button, then Ask About Page, which attaches the page.
    iPhone opens the floating input over the page (the sheet comes with the first prompt); iPad opens the sheet."""
    ios.tap(ids(ios)["aichat"])
    ios.tap('label="Ask About Page"')
    return ios.wait("id=AIChat.ContextChip.AttachedTitle", "exists", 15)


def attached_context(ios):
    """The title of the page attached to the next prompt, or None when nothing is attached."""
    matches = ios.find("id=AIChat.ContextChip.AttachedTitle")
    return matches[0]["label"] if matches else None


def send_contextual_prompt(ios, prompt):
    """Type into the contextual input and submit; ends with the sheet open (iPhone promotes the floating input)."""
    ios.tap(CONTEXTUAL_INPUT)   # iPad opens without focus in the input
    ios.type(CONTEXTUAL_INPUT, prompt)
    ios.wait("id=AIChat.Toolbar.Button.Submit", "enabled", 5)
    ios.tap("id=AIChat.Toolbar.Button.Submit")
    return ios.wait("id=AIChat.ContextualSheet", "exists", 20)


def _contextual_answer_texts(ios):
    """Static texts after the last "Duck.ai said" heading in the native tree, up to the first button ([] if none)."""
    lines = ios.snapshot().get("tree", "").splitlines()
    heads = [i for i, line in enumerate(lines) if (m := _TREE_LINE.match(line)) and m.group(1) == "48"
             and m.group(3) == "Duck.ai said"]
    texts = []
    for line in lines[heads[-1] + 1:] if heads else []:
        m = _TREE_LINE.match(line)
        if m and m.group(1) == "9":
            break
        if m and m.group(1) == "48":
            texts.append(m.group(3))
    return texts


def read_contextual_answer(ios, timeout=90, settle=2.0):
    """The last answer in the sheet (model name first), once it has stopped changing for `settle` seconds.

    The web channel reads the tab, not the sheet, so this reads the sheet's chat from the native tree. Relies on Duck.ai's
    "Duck.ai said" heading (its own wording): if that changes this fails loudly, never passes. Never settles on the model
    name alone or while Duck.ai shows "Generating"."""
    prev, since, last = None, None, ""
    end = time.time() + timeout
    while time.time() < end:
        texts = _contextual_answer_texts(ios)
        last = " ".join(texts)
        if len(texts) > 1 and last == prev and "Generating" not in last:
            since = since or time.time()
            if time.time() - since >= settle:
                return ios._log("contextual answer", [], lambda: last)
        else:
            since = None
        prev = last
        time.sleep(0.5)
    raise Failed(f"contextual answer did not settle within {timeout}s", last=last, runner=dict(code="TIMEOUT"))


def fire_contextual_chat(ios):
    """Fire from the sheet and confirm Delete Chat: the sheet closes and this tab's chat is deleted."""
    ios.tap(CONTEXTUAL_IDS[ios.device]["fire"])
    ios.wait("id=alert.forget-data.confirm", "exists", 5)
    ios.shot("contextual-fire-confirm")
    ios.tap("id=alert.forget-data.confirm")
    return ios.expect_hidden("id=AIChat.ContextualSheet", 10)


def expand_contextual_chat(ios):
    """Move the sheet's chat to its own Duck.ai tab."""
    ios.tap(CONTEXTUAL_IDS[ios.device]["expand"])
    return ios.expect_url_contains("chatID=", 15)


# ---------------------------------------------------------------- Sync & Backup
BROWSING_MENU = {"iphone": "id=Browser.Toolbar.Button.Menu", "ipad": "id=Browser.OmniBar.Button.BrowsingMenu"}
PASSCODE_FIELD = 'app=springboard id="Passcode field"'
CAMERA_PROMPT = 'app=springboard role=alert contains="access your camera"'
SYNC_DEV_PROFILE = {"debug.syncEnvironment": "Development"}
SYNC_FLAGS = {"syncCanUseV2ConnectFlow": True, "syncCanShowV2ConnectCode": True}


def open_settings(ios):
    """Browsing menu, then Settings. On iPad a tap while the menu is still animating in can do nothing, so it taps
    Settings again if the Settings screen hasn't appeared."""
    dismiss_address_bar(ios)
    ios.tap(BROWSING_MENU[ios.device])
    ios.tap('role=button label="Settings"')
    if not ios.exists(SETTINGS_DONE, 5):
        ios.tap('role=button label="Settings"')
    ios.wait(SETTINGS_DONE, "visible", 10)


def open_sync_settings(ios):
    """Settings, then the Sync & Backup row (its label carries the state: "Sync & Backup, Off" or ", On")."""
    open_settings(ios)
    ios.scroll_to('contains="Sync & Backup,"')
    ios.tap('role=button contains="Sync & Backup,"')
    ios.wait('label="Sync & Backup"', "exists", 10)


def unlock_device(ios, timeout=5):
    """Answer the system passcode sheet ("Unlock device to set up Sync & Backup") if it appears; the simulator takes
    any passcode. One unlock stays valid for a short while, so a later gated step may not ask: returns whether it did.
    The sheet belongs to SpringBoard, so its locators carry `app=springboard`."""
    if not ios.exists(PASSCODE_FIELD, timeout):
        return False
    ios.type(PASSCODE_FIELD, "0000")
    ios.tap("app=springboard id=Done")
    ios.expect_hidden(PASSCODE_FIELD, 10)
    return True


def runner_code(e):
    """The runner's error code on a Failed (ALERT_STILL_SHOWN, MATCHES_CHANGED, …), or None."""
    return ((getattr(e, "extra", None) or {}).get("runner") or {}).get("code")


def allow_camera(ios):
    """Allow the camera prompt the code scanner raises, as often as it comes back (it can show twice in a row).
    The simulator has no camera, so a code is always entered through Enter Code."""
    for _ in range(3):
        if not ios.exists(CAMERA_PROMPT, 4):
            return
        try:
            ios.alert("accept", button="Allow")
        except Failed as e:
            if runner_code(e) != "ALERT_STILL_SHOWN":
                raise


def answer_alert(ios, button, timeout=10):
    """Press `button` on the alert showing. A SwiftUI alert can still be up when the runner checks right after the
    press, so wait for it to go and press again only if it stays."""
    try:
        return ios.alert("accept", button=button)
    except Failed as e:
        if runner_code(e) != "ALERT_STILL_SHOWN":
            raise
    try:
        ios.wait("role=alert", "hidden", timeout)
    except Failed:
        ios.alert("accept", button=button)


def copy_in_app(ios, text):
    """Put `text` on the clipboard from inside the app, through Settings > All debug options > Sync > "Paste and Copy
    Recovery Code". Text written from the host (`simctl pbcopy`) never reaches the app's Paste Sync Code. Ends back on
    the Settings list."""
    open_settings(ios)
    ios.scroll_to('label="All debug options"')
    ios.tap('role=button label="All debug options"')
    ios.scroll_to('role=button label="Sync"')
    ios.tap('role=button label="Sync"')
    ios.tap('label="Paste and Copy Recovery Code"')
    ios.type("-", text)
    ios.alert("accept", button="Copy")
    ios.tap("id=BackButton")
    ios.tap("id=BackButton")


def clipboard(ios):
    """The simulator's clipboard, read from the host (read-back only)."""
    p = env.run(["xcrun", "simctl", "pbpaste", ios.d.udid])
    return p.stdout.strip()


def turn_off_and_delete_server_data(ios):
    """From the synced Sync & Backup screen: Turn Off Sync & Backup, "Also delete server data?" on, Turn Off and Delete
    Server Data, Permanently Delete. Ends on the screen with sync off. Refuses unless the screen shows the
    "Dev environment" badge: it never deletes an account on the production server."""
    if not ios.exists('label="Dev environment"', 3):
        raise Failed("refusing to delete Sync server data: the Sync & Backup screen doesn't show \"Dev environment\"")
    ios.scroll_to('role=button label="Turn Off Sync & Backup"')
    ios.tap('role=button label="Turn Off Sync & Backup"')
    unlock_device(ios)
    ios.wait("id=DeleteServerDataToggle", "visible", 10)
    if ios.get("id=DeleteServerDataToggle") != "1":
        ios.tap("id=DeleteServerDataToggle")
    ios.wait("id=TurnOffAndDeleteServerDataButton", "visible", 10)
    ios.tap("id=TurnOffAndDeleteServerDataButton")
    ios.wait('role=alert label="You Can’t Undo This Action."', "exists", 10)
    answer_alert(ios, "Permanently Delete")
    ios.wait('role=button label="I Have a Recovery Code"', "visible", 30)


def close_settings(ios):
    """From Settings or a screen inside it (Sync & Backup, a site's permissions): back to Settings, then Done."""
    for _ in range(3):
        if not ios.exists("id=BackButton", 1):
            break
        try:
            ios.tap("id=BackButton")
        except Failed as e:
            if runner_code(e) != "NOT_FOUND":   # the screen we left can still show its Back button while it slides away
                raise
    ios.wait(SETTINGS_DONE, "visible", 10)
    try:
        ios.tap(SETTINGS_DONE)
    except Failed as e:
        if runner_code(e) != "MATCHES_CHANGED":
            raise
        ios.tap(SETTINGS_DONE)
    ios.wait("id=searchEntry", "exists", 10)


def recover_with_code(ios, code):
    """From the browser, with sync off: I Have a Recovery Code > Recover Synced Data > Enter Code > Paste Sync Code with
    `code`. Returns True on "Sync & Backup enabled" and False on "Sync failed.", which also covers server and network
    errors, so False alone doesn't prove the account is gone."""
    copy_in_app(ios, code)
    ios.scroll_to('contains="Sync & Backup,"')
    ios.tap('role=button label="Sync & Backup, Off"')
    ios.tap('role=button label="I Have a Recovery Code"')
    ios.tap('role=button label="Recover Synced Data"')
    unlock_device(ios, 10)
    allow_camera(ios)
    ios.tap('role=button label="Enter Code"')
    ios.tap('role=button label="Paste Sync Code"')
    end = time.time() + 60
    while time.time() < end:
        if ios.exists("id=SyncSuccessTitle", 1):
            return True
        if ios.exists('role=alert label="Sync failed."', 1):
            ios.alert("accept", button="Got It")
            return False
    raise Failed("recovery showed neither the success screen nor \"Sync failed.\" within 60 s",
                 runner=dict(code="TIMEOUT"))


# ---------------------------------------------------------------- launch promos (features/launch-promos.md)
# A relaunch soon after the app last went to the background skips every launch prompt ("quick return", 30 min).
PROMO_FLAGS = {"skipPromosOnQuickReturn": False}
# Each launch promo's own flag, for a proof that keeps the others out of the way: pin the ones it doesn't prove off.
# The default browser prompt and What's New have no flag.
PROMO_FLAG = {
    "win-back": "winBackOffer",
    "subscription-skipped-onboarding": "subscriptionPromoForReinstallers",
    "subscription-existing-user": "subscriptionPromoForExistingUsers",
    "address-bar-picker": "showAIChatAddressBarChoiceScreen",
    "cookie-opt-in": "cookiePopupOptInDialog",
    "app-rating": "appRatingPromptCoordination",
}


def promo_flags(*keep):
    """PROMO_FLAGS with every promo flag off except those of the promos named in `keep` (keys of PROMO_FLAG), on."""
    return {**PROMO_FLAGS, **{flag: promo in keep for promo, flag in PROMO_FLAG.items()}}


def expect_no_prompt(ios, prompt, wait=8):
    """A launch prompt appears a moment after launch, so absence needs a wait, not an immediate hidden check."""
    ios.check(f"no {prompt} after launch", not ios.exists(prompt, wait))
KEYBOARD_INTRO = "id=UIContinuousPathIntroductionView"


def promo_start(ios):
    """Known state for a launch prompt proof: reinstall and launch as a new install (PROFILE without
    debug.daysSinceInstall, so nothing that needs an aged install shows yet), restore default capture conditions and
    leave the address bar. The age goes back into PROFILE for the next launch: call ios.mark(), then
    relaunch_for_prompt, so the prompt's pixels count."""
    aged = {k: ios.profile.pop(k) for k in ("debug.daysSinceInstall",) if k in ios.profile}
    try:
        ios.reset()
    finally:
        ios.profile.update(aged)
    ios.default_capture_conditions()
    dismiss = [m for m in ios.find(ids(ios)["dismiss"]) if m["hittable"]]
    if dismiss:   # a prompt that needs no age (What's New, win-back) can already cover it
        leave_address_bar(ios)


def leave_address_bar(ios):
    """After a prompt closes, the new-tab page can focus the address bar, and the first keyboard on a new simulator
    brings the system's slide-to-type introduction (Continue). Answers that, then dismisses the bar."""
    if ios.exists(KEYBOARD_INTRO, 1):
        ios.tap('role=button label="Continue"')
    dismiss_address_bar(ios)


def open_debug_screen(ios, title):
    """Hold the browsing menu (a Debug build opens the Debug list), type `title` into the list's Filter and open that
    row. Filter, not scroll: pinned screens appear twice in the list."""
    leave_address_bar(ios)
    ios.long_press(BROWSING_MENU[ios.device])
    ios.wait("id=Debug.List", "exists", 10)
    ios.tap('label="Filter"')
    ios.type("-", title)
    row = f'role=button label="{title}" nth=0'
    ios.tap(row)
    if not ios.exists("id=BackButton", 3) and ios.exists(row, 1):   # the tap can miss while the filtered list settles
        ios.tap(row)
    ios.wait("id=BackButton", "visible", 10)


def close_debug(ios):
    """From a Debug screen one level in (or the list itself): back, then close, to the browser. Back lands on the list
    with its Filter still active, where `Debug.Close` does nothing: iPhone cancels the filter with the search field's
    `label="close"` first; iPad taps outside the Debug popover (the hittable `PopoverDismissRegion`)."""
    if ios.exists("id=BackButton", 1):
        ios.tap("id=BackButton")
    if ios.device == "ipad":
        regions = [i for i, m in enumerate(ios.find("id=PopoverDismissRegion")) if m["hittable"]]
        ios.tap(f"id=PopoverDismissRegion nth={regions[0]}" if regions else "id=Debug.Close")
    else:
        if ios.exists('role=button label="Clear text"', 1):
            ios.tap('role=button label="close"')
        ios.tap("id=Debug.Close")
    ios.wait("id=Debug.List", "hidden", 10)


def reset_modal_cooldown(ios):
    """Debug > Prompt Coordination > Reset Modal Cooldown (Debug Only): the 24 h gap after a launch prompt ends now, so
    the next launch can show another. Proof: Last Modal Appearance reads "Never" (with Last RMF Appearance, two)."""
    open_debug_screen(ios, "Prompt Coordination")
    ios.scroll_to('role=button label="Reset Modal Cooldown (Debug Only)"')
    ios.tap('role=button label="Reset Modal Cooldown (Debug Only)"')
    ios.eventually("Last Modal Appearance reads Never", lambda: len(ios.find('label="Never"')) >= 2)
    close_debug(ios)


def debug_action(ios, screen, button):
    """Open a Debug screen and press one of its buttons, then return to the browser."""
    open_debug_screen(ios, screen)
    ios.scroll_to(f'role=button label="{button}"')
    ios.tap(f'role=button label="{button}"')
    close_debug(ios)


def relaunch_for_prompt(ios, prompt, timeout=15, tries=2):
    """Relaunch (PROFILE is applied again) until `prompt` shows. A fresh install's first statistics request can reset
    the install age that debug.daysSinceInstall set, so a prompt that needs an aged install may need a second launch.
    Returns the attempt it showed on."""
    for attempt in range(1, tries + 1):
        ios.launch()
        if ios.exists(prompt, timeout):
            return attempt
    raise Failed(f"{prompt} didn't show after {tries} launches", runner=dict(code="NOT_FOUND"))


# ---------------------------------------------------------------- tracing (no effect outside a traced device run)
NOT_STEPS = {"ids"}   # helpers that take `ios` but aren't a user action


def _feature_maps():
    """{step name: feature map name} from ../../features/. A step belongs to the feature whose step bullets
    ("- **Send.** `steps.send_duckai_prompt(ios, prompt)` …") name it, preferring a map that writes it as a call;
    otherwise to shared-steps when shared-steps.md documents it. A step no map names has no entry."""
    folder = os.path.join(env.SKILL, "features")
    called, named, shared = {}, {}, set()
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if not name.endswith(".md") or name == "README.md":
            continue
        with open(os.path.join(folder, name)) as f:
            text = f.read()
        if name == "shared-steps.md":
            shared.update(re.findall(r"steps\.(\w+)", text))
            for bullet in re.findall(r"^- `.*", text, re.M):   # "- `tab_count`, `expect_tab_count`: …"
                shared.update(re.findall(r"`(\w+)`", bullet.split(":", 1)[0]))
            continue
        for bullet in re.findall(r"^- \*\*.*(?:\n  .*)*", text, re.M):
            for step in re.findall(r"steps\.(\w+)\(", bullet):
                called.setdefault(step, name[:-3])
            for step in re.findall(r"steps\.(\w+)", bullet):
                named.setdefault(step, name[:-3])
    return {**{step: "shared-steps" for step in shared}, **named, **called}


def _traced_step(fn, maps):
    import functools

    @functools.wraps(fn)
    def step(*args, **kw):
        if vtrace.current() is None:
            return fn(*args, **kw)
        if not vtrace.inside("step"):   # a step called by another step is part of that one
            vtrace.count("step_call", step=fn.__name__)
        with vtrace.span("step", fn.__name__, map=maps.get(fn.__name__)):
            try:
                return fn(*args, **kw)
            except Exception as e:
                note_gap(e)
                raise
    return step


def _trace_steps():
    import inspect
    maps = _feature_maps()
    for name, fn in list(globals().items()):
        if (inspect.isfunction(fn) and fn.__module__ == __name__ and not name.startswith("_") and name not in NOT_STEPS
                and list(inspect.signature(fn).parameters)[:1] == ["ios"]):
            globals()[name] = _traced_step(fn, maps)


_trace_steps()
