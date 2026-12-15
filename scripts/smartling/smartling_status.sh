#!/bin/bash
set -uo pipefail
JOB="$1" python3 - <<'PY'
import asyncio, json, os, sys
from pathlib import Path
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials
import string_catalogs as sc

JOB = os.environ["JOB"]
LOCALES = {'de-DE': 'de', 'pl-PL': 'pl'}


async def call(make):
    for attempt in range(10):
        try:
            result = await make()
            await asyncio.sleep(1.2)
            return result
        except RuntimeError as error:
            if '429' not in str(error) or attempt == 9:
                raise
            await asyncio.sleep(min(60, 5 * 2 ** attempt))


def repo_catalog(uri):
    name = uri.rsplit('/', 1)[-1]
    path = Path(name.replace('~', '/'))
    return sc.load(path) if path.exists() else None


async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        files = await call(lambda: c.get_job_files(JOB))
        open_hashes = {}
        for uri in files:
            status = await call(lambda: c.get_file_status(uri))
            print("\nFILE", uri.rsplit('/', 1)[-1], "total", status.get('totalStringCount'),
                  {i['localeId']: i.get('completedStringCount') for i in status.get('items', []) if i['localeId'] in LOCALES})
            repo = repo_catalog(uri)
            for smartling, loc in LOCALES.items():
                downloaded = json.loads(await call(lambda: c.download_file(uri, smartling)))
                for key, entry in downloaded['strings'].items():
                    locs = entry.get('localizations', {})
                    mine = locs.get(smartling) or locs.get(loc)
                    if mine is not None and sc.is_translated(mine):
                        continue
                    repo_loc = repo and repo['strings'].get(key, {}).get('localizations', {}).get(loc)
                    repo_state = 'missing' if not repo_loc else ('translated' if sc.is_translated(repo_loc) else 'partial')
                    print("  OPEN", smartling, key, "| smartling:", 'missing' if mine is None else json.dumps(mine, ensure_ascii=False)[:160], "| repo:", repo_state)
                if repo:
                    for key, entry in repo['strings'].items():
                        if entry.get('shouldTranslate') is False or entry.get('extractionState') == 'stale':
                            continue
                        rl = entry.get('localizations', {}).get(loc)
                        if rl is None or not sc.is_translated(rl):
                            got = downloaded['strings'].get(key, {}).get('localizations', {})
                            sl = got.get(smartling) or got.get(loc)
                            if sl is not None and sc.is_translated(sl):
                                print("  DONE_IN_SMARTLING_NOT_REPO", smartling, key)
            items = (await call(lambda: c._request('GET', f'/strings-api/v2/projects/{pid}/source-strings',
                                                   params={'fileUri': uri, 'limit': '500'})))['response']['data'].get('items', [])
            if items and not open_hashes:
                print("  SAMPLE_ITEM_FIELDS", sorted(items[0].keys()))
            for it in items:
                open_hashes[it['hashcode']] = (it.get('stringVariant') or it.get('stringText', ''))[:60]
        jobs = await call(lambda: c.find_job_uids_by_strings(list(open_hashes), list(LOCALES)))
        print("\nJOBS HOLDING THESE FILES' STRINGS")
        for uid in jobs:
            j = await call(lambda: c.get_job(uid))
            print("  ", uid, j.get('jobName'), j.get('jobStatus'))

asyncio.run(main())
PY
echo done > status_message.txt
