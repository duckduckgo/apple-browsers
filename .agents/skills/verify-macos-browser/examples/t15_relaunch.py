"""relaunch() restarts the app mid-proof on the same build and launch settings with its data kept: after DuckDuckGo > Quit and after a forced quit, a new process runs, the bookmarks bar and a page's stored value survive, the address bar's URL can still be read, and pixels and app.log follow the new process."""
import os
import re

FLAGS = {}
LIVE = []           # local fixture pages only
AUTOMATION = True   # for navigate() and url()

BAR = "BookmarksBarViewController.bookmarksBarCollectionView"


def process(mac):
    """The running app's pid and start time, read by doctor, which also checks the binary is this build."""
    # _do("doctor") and _do("logs") check the harness itself; a feature proof needs only relaunch().
    m = re.search(r"^pid=(\d+) started=(\d+)", mac._do("doctor"), re.M)
    return int(m[1]), int(m[2])


def after_relaunch(mac, before, pid, how):
    now = process(mac)
    mac.check(f"{how}: a new process runs (pid {before[0]} -> {now[0]})", now[0] != before[0] and now[1] >= before[1])
    mac.check(f"{how}: relaunch() returned the running pid", pid == now[0])
    mac.expect_tab_count(1)
    mac.check(f"{how}: the bookmarks bar is still shown", bool(mac.find(BAR)))
    token = mac.token("t11")
    mac.navigate(mac.fixture_url(token))
    mac.expect_url_contains(token)   # url() answers: the new process got the automation port and token
    mac.eventually(f"{how}: the page's stored value survived", lambda: mac.find("stored: present"))
    mac.mark()
    mac.key("cmd+t")
    mac.expect_tab_count(2)
    mac.expect_pixel("m_mac_new-tab-page_loading_time")
    mac.key("cmd+w")
    mac.expect_tab_count(1)
    return now


def run(mac):
    first = process(mac)
    mac.navigate(mac.fixture_url(mac.token("t11")))
    mac.eventually("a first load finds nothing stored", lambda: mac.find("stored: empty"))
    mac.check("no bookmarks bar yet", not mac.find(BAR))
    mac.key("shift+cmd+b")
    mac.eventually("the bookmarks bar shows", lambda: mac.find(BAR))
    mac.shot("before")

    second = after_relaunch(mac, first, mac.relaunch(), "Quit")
    mac.shot("after-quit")
    third = after_relaunch(mac, second, mac.relaunch(force=True), "forced")
    mac.shot("after-kill")

    mac._do("logs")
    with open(os.path.join(mac.evidence, "app.log"), errors="replace") as f:
        log = f.read()
    for pid in (first[0], second[0], third[0]):
        mac.check(f"app.log has lines from pid {pid}", f"[{pid}:" in log)
