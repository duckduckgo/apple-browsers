#!/bin/bash
set -uo pipefail
python3 - <<'PY'
import asyncio, sys, time
from pathlib import Path
import aiohttp
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

STAMP = time.strftime('%H%M%S')
CATALOG = "pau/seed-test/153354/first.xcstrings"
JOB = "x9gqnzjgd3vn"
SEEDS = [('ios', 'Localizable.strings', 'en.strings', 'pl.strings'),
         ('stringsdict', 'Localizable.stringsdict', 'en.stringsdict', 'pl.stringsdict')]


def form(fields, path):
    f = aiohttp.FormData()
    for k, v in fields.items():
        f.add_field(k, v)
    f.add_field('file', path.read_bytes(), filename=path.name)
    return f


async def polish(c, uri):
    st = await c.get_file_status(uri)
    done = next((i.get("completedStringCount") for i in st.get("items") or [] if i.get("localeId") == "pl-PL"), None)
    return st.get("totalStringCount"), done


async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        job_files = [u for u in await c.get_job_files(JOB) if u.endswith('~Localization~Localizable.xcstrings')]
        watch = [CATALOG] + job_files
        for uri in watch:
            print("BEFORE", uri.split('/')[-1], await polish(c, uri))
        for file_type, name, en, pl in SEEDS:
            uri = f"pau/seed-test/{STAMP}/{name}"
            try:
                await c._request('POST', f'/files-api/v2/projects/{pid}/file',
                                 data=form({'fileUri': uri, 'fileType': file_type}, Path('seed-test') / en))
                await asyncio.sleep(15)
                print("UPLOADED", name, await polish(c, uri))
                data = await c._request('POST', f'/files-api/v2/projects/{pid}/locales/pl-PL/file/import',
                                        data=form({'fileUri': uri, 'fileType': file_type,
                                                   'translationState': 'PUBLISHED', 'overwrite': 'false'},
                                                  Path('seed-test') / pl))
                r = data.get('response', {}).get('data', {})
                print("IMPORT", name, "strings", r.get('stringCount'), "words", r.get('wordCount'),
                      "errors", len(r.get('translationImportErrors') or []))
                for e in (r.get('translationImportErrors') or [])[:3]:
                    print("  error:", e.get('importErrorReason') or e.get('errorMessage'))
            except RuntimeError as error:
                print("FAILED", name, error)
        for n in range(10):
            await asyncio.sleep(15)
            for uri in watch:
                print("AFTER", n, uri.split('/')[-1], await polish(c, uri))

asyncio.run(main())
PY
echo done > status_message.txt
