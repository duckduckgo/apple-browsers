#!/bin/bash
set -uo pipefail
git fetch --quiet --depth=1 origin pau/macos-xcstrings-smartling
git worktree add --quiet --detach /tmp/mac FETCH_HEAD
MAC_CHECKOUT=/tmp/mac python3 seed-gen/gen.py seed-all | tail -1
python3 /tmp/mac/scripts/smartling/string_catalogs.py export --platform macOS --out-dir /tmp/mac-export
python3 - <<'PY'
import asyncio, json, plistlib, sys, time
from pathlib import Path
import aiohttp
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

STAMP = time.strftime('%m%d-%H%M%S')
JOB = "bcip61bekff2"
KEY = 'omnibar.notification.trackers.blocked'
CATALOG = 'macOS~DuckDuckGo~Localization~Localizable.xcstrings'
SEED = Path('seed-all/06-Localizable')
LOCALES = {'de': 'de-DE', 'es': 'es-ES', 'fr': 'fr-FR', 'it': 'it-IT', 'nl': 'nl-NL', 'pt': 'pt-PT'}


def form(fields, name, content):
    f = aiohttp.FormData()
    for k, v in fields.items():
        f.add_field(k, v)
    f.add_field('file', content, filename=name)
    return f


def trackers(locale):
    entry = plistlib.loads((SEED / f'{locale}.stringsdict').read_bytes())[KEY]
    for form_name in ('zero', 'two', 'few', 'many'):
        entry['trackers'].pop(form_name, None)
    return plistlib.dumps({KEY: entry})


async def call(make):
    for attempt in range(10):
        try:
            result = await make()
            await asyncio.sleep(1.5)
            return result
        except RuntimeError as error:
            if '429' not in str(error) or attempt == 9:
                raise
            await asyncio.sleep(min(60, 5 * 2 ** attempt))


async def show(c, uri):
    for loc, smartling in LOCALES.items():
        text = await call(lambda: c.download_file(uri, smartling))
        localization = json.loads(text)['strings'][KEY]['localizations']
        print("CATALOG", smartling, json.dumps(localization.get(smartling) or localization.get(loc), ensure_ascii=False)[:400])


async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        uri = next(u for u in await call(lambda: c.get_job_files(JOB)) if u.endswith(CATALOG))
        print("JOB FILE", uri)
        await show(c, uri)

asyncio.run(main())
PY
echo done > status_message.txt
