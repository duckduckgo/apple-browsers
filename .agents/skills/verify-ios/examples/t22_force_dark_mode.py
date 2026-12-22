"""In dark mode, Force Dark Mode for Websites darkens an open page without reloading it.
Turning it off restores the original colors on the next load. Choosing the Light app theme hides the switch.
"""
from verify_ios import steps

FLAGS = {"forceDarkModeOnWebsites": True}
PROFILE = {"settings.theme": "systemDefault"}
SWITCH = 'role=switch label="Force Dark Mode for Websites"'
FOOTER = 'role=statictext label="Gives websites a dark appearance if you’re using dark theme."'

# The regular fixture already follows the system appearance. This page stays white on its own.
PAGE = """<!doctype html>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>body { background: white; color: black; font: 18px system-ui; margin: 24px }</style>
<h1>Reading at night</h1>
<p>This page has no dark theme.</p>
<script>document.documentElement.dataset.loadId = crypto.getRandomValues(new Uint32Array(4)).join("-");</script>
"""
READ = r"""
    const style = getComputedStyle(document.body);
    const rgb = color => color.match(/\d+/g).slice(0, 3).map(Number);
    return {loadId: document.documentElement.dataset.loadId, dark: matchMedia("(prefers-color-scheme: dark)").matches,
            scheme: document.documentElement.getAttribute("data-darkreader-scheme"),
            background: rgb(style.backgroundColor), text: rgb(style.color)};
"""


def load_light_page(ios, url):
    steps.open_url(ios, url)
    ios.expect_web_text("h1", "Reading at night")
    page = ios.eval(READ)
    ios.check("page shows black text on white while iOS is dark",
              page["dark"] and page["background"] == [255, 255, 255] and page["text"] == [0, 0, 0], page)
    return page["loadId"]


def dark_page(ios):
    page = ios.eval(READ)
    # A temporary fallback can darken the page before Dark Reader has applied its theme.
    if page["scheme"] == "dark" and max(page["background"]) < 80 and min(page["text"]) > 175:
        return page


def open_appearance(ios):
    steps.open_settings(ios)
    ios.scroll_to('role=button label="Appearance"')
    ios.tap('role=button label="Appearance" nth=0')  # outer row and nested button share a label
    ios.expect_visible(SWITCH)


def toggle(ios, enabled):
    open_appearance(ios)
    state = "enabled" if enabled else "disabled"
    ios.check("switch starts off" if enabled else "switch stayed on", ios.get(SWITCH) == ("0" if enabled else "1"))
    ios.mark()
    ios.tap('role=switch label="" nth=0')  # the control under Theme, inside the labeled row
    ios.eventually(f"Force Dark Mode for Websites is {state}", lambda: ios.get(SWITCH) == ("1" if enabled else "0"))
    ios.expect_pixel(f"m_web_extension_dark_reader_{state}_ios_{ios.form_factor}")
    ios.shot(state)
    steps.close_settings(ios)


def run(ios):
    steps.fresh_start(ios)
    ios.appearance("dark")
    ios.note(f"On {ios.device}, exercise force-dark-mode-toggle, force-dark-mode-page and force-dark-mode-theme "
             "through the browsing menu > Settings > Appearance.")
    url = steps.serve("reading.html", PAGE) + "?token=" + ios.token("reading")
    original = load_light_page(ios, url)
    ios.shot("white-page")

    toggle(ios, True)
    dark = ios.eventually("the open page has light text on a dark background", lambda: dark_page(ios), timeout=20)
    ios.check("the page did not reload", dark["loadId"] == original, dark)
    ios.shot("dark-page")

    toggle(ios, False)
    reloaded = load_light_page(ios, url + "&reload=1")
    ios.check("the light page is a new document", reloaded != original)
    ios.shot("white-again")

    open_appearance(ios)
    ios.wait(FOOTER, "exists")
    ios.tap('role=button label="System Default"')
    ios.tap('role=button label="Light"')
    ios.expect_hidden('role=button label="System Default"')
    ios.expect_visible('role=button label="Light"')
    ios.expect_hidden(SWITCH)
    ios.expect_hidden(FOOTER)
    ios.shot("light-theme")
    steps.close_settings(ios)
