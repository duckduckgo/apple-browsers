#!/bin/bash
set -uo pipefail
python3 - <<'PY'
import asyncio, sys, json, time
from pathlib import Path
import aiohttp
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

STAMP = time.strftime('%H%M%S')
FIRST = f"pau/seed-test/{STAMP}/first.xcstrings"
SECOND = f"pau/seed-test/{STAMP}/second.xcstrings"
SOURCE = Path('seed-test/source.xcstrings')


async def polish(c, uri):
    st = await c.get_file_status(uri)
    for i in st.get("items") or []:
        if i.get("localeId") == "pl-PL":
            return st.get("totalStringCount"), i.get("completedStringCount")
    return st.get("totalStringCount"), None


async def import_polish(c, uri, path):
    form = aiohttp.FormData()
    form.add_field('fileUri', uri)
    form.add_field('fileType', 'xcstrings')
    form.add_field('translationState', 'PUBLISHED')
    form.add_field('overwrite', 'false')
    form.add_field('file', path.read_bytes(), filename=path.name)
    try:
        data = await c._request('POST', f'/files-api/v2/projects/{c.creds.project_id}/locales/pl-PL/file/import',
                                data=form)
    except RuntimeError as error:
        print("IMPORT", path.name, "failed:", error)
        return 0
    r = data.get('response', {}).get('data', {})
    print("IMPORT", path.name, "strings", r.get('stringCount'), "words", r.get('wordCount'),
          "errors", len(r.get('translationImportErrors') or []))
    for e in (r.get('translationImportErrors') or [])[:3]:
        print("  error:", e.get('importErrorReason') or e.get('errorMessage'))
    return r.get('stringCount') or 0


async def settle(c, uri, label):
    last = None
    for _ in range(12):
        last = await polish(c, uri)
        print(label, "total", last[0], "pl-PL completed", last[1])
        await asyncio.sleep(10)
    return last


async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        await c.upload_file(SOURCE, FIRST)
        await asyncio.sleep(20)
        print("BEFORE", FIRST, await polish(c, FIRST))
        imported = await import_polish(c, FIRST, Path('seed-test/pl-PL.xcstrings'))
        if not imported:
            imported = await import_polish(c, FIRST, Path('seed-test/pl.xcstrings'))
        await settle(c, FIRST, "AFTER first")
        await c.upload_file(SOURCE, SECOND)
        await asyncio.sleep(20)
        await settle(c, SECOND, "NEW FILE second")

asyncio.run(main())
PY
echo done > status_message.txt
