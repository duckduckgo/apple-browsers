"""Tabs by pointer: right-click → Duplicate Tab, drag the duplicate off the window into a new window, drag it back onto the first window's tab bar, middle-click to close it, then Mute Tab on a tab playing sound."""
FLAGS = {}          # no feature flag gates the tab bar, its context menu, drag and drop or mute
LIVE = []           # the page that plays sound is a data: URL
AUTOMATION = True   # for navigate()
# Room right of the window for the torn-off one: a window over the first one's tab bar is refused as COVERED.
CONDITIONS = dict(window=(20, 200, 1080, 600))

BARS = "TabBarViewController.CollectionView.ScrollView"   # one per window, front window first
TONE = ("data:text/html,<title>tone</title><button onclick=\"c=new AudioContext();o=c.createOscillator();"
        "g=c.createGain();g.gain.value=0.05;o.connect(g).connect(c.destination);o.start()\">Play tone</button>")


def run(mac):
    mac.expect_tab_count(1)
    mac.click("TabBarViewItem", button="right")
    mac.press("duplicateAction:")
    mac.expect_tab_count(2)

    mac.drag("TabBarViewItem", nth=1, by=(1100, 0))   # dropped off the window, more than 100 pt from the tab bar
    mac.eventually("a second window", lambda: len(mac.find(BARS)) == 2)
    mac.expect_tab_count(1)   # the new window is in front with the dragged tab
    mac.shot("torn-off")

    mac.drag("TabBarViewItem", nth=0, to=BARS, to_nth=1)   # onto the first window's tab bar
    mac.eventually("the emptied window closed", lambda: len(mac.find(BARS)) == 1)
    mac.expect_tab_count(2)
    mac.shot("dropped-back")

    mac.click("TabBarViewItem", nth=1, button="middle")
    mac.expect_tab_count(1)

    mac.navigate(TONE)   # setup: a page that plays sound once clicked
    mac.eventually("the page shows its button", lambda: mac.find("Play tone"))
    mac.click("Play tone")
    mac.eventually("the tab shows its mute button", lambda: mac.find("TabBarViewItem.muteButton"))
    mac.click("TabBarViewItem", button="right")
    mac.press("muteUnmuteSiteAction:")
    mac.eventually("the tab is muted", lambda: any('title="Unmute Tab"' in line for line in mac.find("TabBarViewItem.muteButton")))
    mac.shot("muted")
