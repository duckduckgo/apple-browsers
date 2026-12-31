"""Import Chats… shows under Recent Chats in the menu bar's Duck.ai menu and in More options → Duck.ai while aiChatImport is on, and each opens Duck.ai's import link (duck.ai/import) in a new selected tab."""
FLAGS = {"aiChatImport": True}   # the item's flag; Duck.ai itself is on by default
LIVE = ["duck.ai", "improving.duckduckgo.com"]   # the import link loads the live Duck.ai web app and its telemetry host
AUTOMATION = True   # for url()

IMPORT = "importChatsTapped"           # Import Chats… (an NSMenuItem's AX id is its action's selector name)
DELETE_ALL = "deleteAllChatsTapped"    # Delete All Chats..., in the same menu: shows the menu is open and read
OPTIONS = "NavigationBarViewController.optionsButton"


def nth_match(mac, query, marker):
    """The nth= of the one find(query) match whose description contains marker: "Duck.ai" also matches the tab bar's
    "Ask Duck.ai" pill, the New Tab Page's switcher, page text and items of closed menus."""
    matches = mac.find(query)
    # press and click count nth= among the best tier only (exact id, then exact title, description or value, then
    # contains), so count the same way.
    exact_id = [m for m in matches if f"id={query} " in m + " "]
    exact_text = [m for m in matches if any(f'{k}="{query}"' in m for k in ("title", "desc", "value"))]
    tier = exact_id or exact_text or matches
    hits = [i for i, line in enumerate(tier) if marker in line]
    mac.check(f"one {marker} among the {query!r} matches", len(hits) == 1, " | ".join(matches))
    return hits[0]


def open_menu_bar_duckai(mac):
    mac.click("Duck.ai", nth=nth_match(mac, "Duck.ai", "AXMenuBarItem"))


def open_more_options_duckai(mac):
    mac.click(OPTIONS)
    # The item holding the Duck.ai submenu has its own action (a new chat): a click runs it, hovering opens the submenu.
    mac.hover("newAiChat:")


def import_item_on_screen(mac):
    """The Import Chats… item of an open menu: items of closed menus stay in the tree with a 0x0 frame."""
    return [line for line in mac.find(IMPORT) if not line.endswith(" 0x0")]


def run(mac):
    tabs = mac.tab_count()   # not 1 on --target mac, where the Debug app may restore its session

    # duckai-tab-import-chats: menu bar → Duck.ai → Import Chats…
    open_menu_bar_duckai(mac)
    mac.eventually("Import Chats… shows in the open menu bar Duck.ai menu", lambda: import_item_on_screen(mac))
    mac.note("menu bar Duck.ai menu open: " + " | ".join(mac.find(IMPORT) + mac.find(DELETE_ALL)))
    mac.press(IMPORT)
    mac.expect_tab_count(tabs + 1)
    mac.expect_url_contains("duck.ai/import")
    mac.shot("import-tab-from-menu-bar")

    # duckai-tab-import-chats: More options (⋯) → Duck.ai → Import Chats…
    open_more_options_duckai(mac)
    mac.eventually("Import Chats… shows in the open More options → Duck.ai submenu", lambda: import_item_on_screen(mac))
    shown = import_item_on_screen(mac)
    mac.note("More options → Duck.ai open: " + " | ".join(mac.find(IMPORT) + mac.find(DELETE_ALL)))
    mac.press(IMPORT, nth=mac.find(IMPORT).index(shown[0]))   # every match is an exact id: find's order is press's
    mac.expect_tab_count(tabs + 2)
    mac.expect_url_contains("duck.ai/import")
    mac.shot("import-tab-from-more-options")
