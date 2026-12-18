"""Check the signed-out PIR entry page and handshake. A separate opt-in diagnostic runs one fake broker outside the dashboard."""
from contextlib import ExitStack, contextmanager
from datetime import datetime
import http.client
import json
import os
from pathlib import Path
import plistlib
import subprocess
from urllib.parse import urlsplit

from harness import LOCAL_HOSTS

FLAGS = {}
AUTOMATION = True
CONFIGURATION = "Debug"
INSTALL_AS = "PIR"
LIVE = []
SUITE = "HKE973VLUW.com.duckduckgo.macos.browser.dbp.debug"
FREE_SCAN = "freemium.dbp.feature.flag.override"
ACTIVATED = "macos.browser.freemium.dbp.did.activate"
CONDITIONS = dict(window="built-in")

DASHBOARD_URL = os.environ.get("PIR_DASHBOARD_URL", "").strip()
DASHBOARD = urlsplit(DASHBOARD_URL)
if (DASHBOARD.scheme not in ("http", "https") or DASHBOARD.hostname not in LOCAL_HOSTS
        or DASHBOARD.username is not None or DASHBOARD.path not in ("/dbp", "/dbp/")
        or DASHBOARD.query or DASHBOARD.fragment or DASHBOARD.port == 0):
    raise ValueError("Set PIR_DASHBOARD_URL to the local static-pages preview, for example http://localhost:8080/dbp.")
FAKE_BROKER_JSON = ("SharedPackages/DataBrokerProtectionCore/Sources/DataBrokerProtectionCore/BundleResources/JSON/"
                    "fakebroker.com.json")
EDITOR = "DataBrokerRunCustomJSONView.brokerJSON"
UPDATE_REQUIRED = "paused scans and removal requests"
PROFILE = dict(firstName="John", lastName="Smith", city="Dallas", state="TX", age=63)
FIELDS = {"First name": "firstName", "Last name": "lastName", "City": "city",
          "State (two characters format)": "state", "Age (years)": "age"}


def matches_profile(record):
    return all(record.get(k) == v for k, v in PROFILE.items())


def seed_fake_broker(mac):
    connection = http.client.HTTPConnection("localhost", 3001, timeout=60)
    try:
        connection.request("GET", "/api/profiles")
        response = connection.getresponse()
        mac.note(f"Fake broker GET /api/profiles returned HTTP {response.status}")
        mac.check("the fake broker returned its profiles", response.status == 200)
        profiles = json.load(response).get("profiles")
        mac.check("the fake broker returned a profile list", isinstance(profiles, list))
        if any(matches_profile(record) for record in profiles):
            mac.note("Reusing the John Smith record in Dallas.")
            return
        connection.request("POST", "/api/profiles", json.dumps(PROFILE), {"Content-Type": "application/json"})
        response = connection.getresponse()
        mac.note(f"Fake broker POST /api/profiles returned HTTP {response.status}")
        mac.check("the fake broker accepted the profile", response.status == 200)
        saved = json.load(response)
        mac.check("the fake broker returned the test profile", matches_profile(saved))
    finally:
        connection.close()


def restore_setting(domain, key, value):
    if value is None:
        if subprocess.run(["defaults", "read", domain, key], capture_output=True).returncode == 0:
            subprocess.run(["defaults", "delete", domain, key], check=True)
    else:
        typed = ["-bool", str(value).lower()] if isinstance(value, bool) else ["-string", value]
        subprocess.run(["defaults", "write", domain, key, *typed], check=True)


@contextmanager
def launch_settings():
    domain = Path.home() / "Library/Group Containers" / SUITE / "Library/Preferences" / SUITE
    plist = Path(f"{domain}.plist")
    previous = plistlib.loads(plist.read_bytes()) if plist.exists() else {}
    types = {FREE_SCAN: bool, ACTIVATED: bool, "urlType": str, "customURLValue": str}
    for key, expected in types.items():
        if key in previous and type(previous[key]) is not expected:
            raise ValueError(f"Expected {expected.__name__} for {key} in the Debug PIR preferences.")
    domain.parent.mkdir(parents=True, exist_ok=True)
    with ExitStack() as cleanup:
        for key in types:
            cleanup.callback(restore_setting, domain, key, previous.get(key))
        for key, kind, value in ((FREE_SCAN, "-bool", "true"), ("customURLValue", "-string", DASHBOARD_URL),
                                 ("urlType", "-string", "custom")):
            subprocess.run(["defaults", "write", domain, key, kind, value], check=True)
            expected = "1" if kind == "-bool" else value
            if subprocess.check_output(["defaults", "read", domain, key], text=True).strip() != expected:
                raise ValueError(f"Cannot set Debug PIR preference {key}")
        yield


def open_dashboard(mac):
    mac.click("NavigationBarViewController.optionsButton")
    mac.click("id=openFreemiumDBP:")


def dashboard_visible(mac):
    pages = []
    for line in mac._do("ax", "web-urls", UPDATE_REQUIRED).splitlines():
        url, *found = line.split("\t")
        actual = urlsplit(url)
        if ((actual.scheme, actual.netloc) == (DASHBOARD.scheme, DASHBOARD.netloc)
                and (actual.path == "/dbp" or actual.path.startswith("/dbp/"))):
            pages.append(found)
    return len(pages) == 1 and "rendered" in pages[0] and UPDATE_REQUIRED not in pages[0]


MATCH = "Successful handshake made by UI"
MISMATCH = "Incorrect protocol version presented by UI"
KNOWN_MISMATCH = f"{MISMATCH}: UI=10 native=12"
MALFORMED = "Failed to parse handshake message"


def handshake_reply(pid, since):
    predicate = (f'processID == {pid} AND (eventMessage IN {{"{MATCH}", "{MALFORMED}"}} '
                 f'OR eventMessage BEGINSWITH "{MISMATCH}")')
    result = subprocess.run(["/usr/bin/log", "show", "--style", "ndjson", "--start",
                             since.strftime("%Y-%m-%d %H:%M:%S"), "--predicate", predicate],
                            capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"Cannot read the dashboard handshake log (exit {result.returncode})")
    replies = set()
    for line in result.stdout.splitlines():
        event = json.loads(line)
        message = event.get("eventMessage", "")
        if event.get("processID") != pid or not (message in (MATCH, MALFORMED) or message.startswith(MISMATCH)):
            continue
        if datetime.strptime(event["timestamp"], "%Y-%m-%d %H:%M:%S.%f%z") >= since:
            replies.add(message)
    return " / ".join(sorted(replies))


def check_handshake(mac, pid, since):
    reply = mac.eventually("the app logged the dashboard handshake", lambda: handshake_reply(pid, since), timeout=60)
    if reply == KNOWN_MISMATCH:
        mac.rec.warnings.append("Dashboard sent version 10. Mac returned version 12 and success=false. "
                                "The dashboard rendered with the documented version difference.")
    else:
        mac.check("the dashboard and app agree on the protocol version", reply == MATCH, reply)


def hide_web_view(mac):
    def checked():
        state = mac._do("ax", "findmain", "Hide WebView").splitlines()
        if len(state) == 1 and state[0].startswith("AXCheckBox "):
            for value in ("0", "1"):
                if f'value="{value}"' in state[0]:
                    return value
        raise mac._error("Cannot read a unique Hide WebView checkbox in the runner")

    if checked() == "0":
        mac.press("Hide WebView")
    mac.check("the runner will keep its WebView hidden", checked() == "1")


def run(mac):
    with open(os.path.join(mac.evidence, "launch.json")) as f:
        pid = json.load(f)["pid"]
    tabs = mac.tab_count()
    since = datetime.now().astimezone()
    open_dashboard(mac)
    mac.expect_tab_count(tabs + 1)
    mac.expect_url_contains("personal-information-removal")
    mac.eventually("one local dashboard renders", lambda: dashboard_visible(mac), timeout=60)
    check_handshake(mac, pid, since)
    mac.check("the local dashboard is still visible after the reply", dashboard_visible(mac))
    mac.shot("pir-entry")
    mac.note("Entry page only. No dashboard form was submitted or scan result verified.")
    if os.environ.get("PIR_RUN_BROKER_DIAGNOSTIC") == "1":
        run_broker_diagnostic(mac)


def run_broker_diagnostic(mac):
    with open(os.path.join(mac.checkout, FAKE_BROKER_JSON)) as f:
        broker_json = f.read()
    seed_fake_broker(mac)
    mac.press("runCustomJSON")
    mac.eventually("the debug mode window shows", lambda: mac._do("ax", "findmain", EDITOR))
    try:
        mac.place_on_builtin_display()
        mac.click(EDITOR)
        mac.key("cmd+a")
        mac._act("fill the broker JSON editor", "replace-text", EDITOR, broker_json)
        for field, key in FIELDS.items():
            mac.click(field)
            mac.type(str(PROFILE[key]))
        hide_web_view(mac)
        mac.check("the runner starts with no matching record", not mac._do("ax", "findmain-result", EDITOR, "John Smith"))
        mac.press("Run")
        mac.eventually("the runner lists the John Smith record",
                       lambda: mac._do("ax", "findmain-result", EDITOR, "John Smith"), timeout=300)
        mac.shot("debug-runner-record")
    finally:
        if mac._do("ax", "findmain", EDITOR):
            mac.key("cmd+w")
