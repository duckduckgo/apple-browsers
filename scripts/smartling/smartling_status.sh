#!/bin/bash
set -uo pipefail
git fetch --quiet --depth=1 origin pau/macos-xcstrings-smartling
git worktree add --quiet --detach /tmp/mac FETCH_HEAD
MAC_CHECKOUT=/tmp/mac python3 seed-gen/gen.py seed-all | tail -3
python3 - <<'PY'
import asyncio, json, sys, time
from pathlib import Path
import aiohttp
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

STAMP = time.strftime('%m%d-%H%M%S')
JOB = "bcip61bekff2"
SEED = Path('seed-all')
LOCALES = {'de': 'de-DE', 'es': 'es-ES', 'fr': 'fr-FR', 'it': 'it-IT', 'nl': 'nl-NL', 'pl': 'pl-PL', 'pt': 'pt-PT', 'ru': 'ru-RU'}
FILE_TYPES = {'strings': 'ios', 'stringsdict': 'stringsdict'}


def form(fields, path):
    f = aiohttp.FormData()
    for k, v in fields.items():
        f.add_field(k, v)
    f.add_field('file', path.read_bytes(), filename=path.name)
    return f


async def call(make):
    for attempt in range(10):
        try:
            result = await make()
            await asyncio.sleep(1)
            return result
        except RuntimeError as error:
            if '429' not in str(error) or attempt == 9:
                raise
            await asyncio.sleep(min(60, 5 * 2 ** attempt))


async def job_progress(c, uris):
    total, done = 0, {loc: 0 for loc in LOCALES.values()}
    for uri in uris:
        st = await call(lambda: c.get_file_status(uri))
        total += st.get("totalStringCount") or 0
        for i in st.get("items") or []:
            if i.get("localeId") in done:
                done[i["localeId"]] += i.get("completedStringCount") or 0
    return total, done


async def main():
    manifest = json.loads((SEED / 'manifest.json').read_text())
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        job_files = await call(lambda: c.get_job_files(JOB))
        print("JOB", JOB, "files", len(job_files))
        print("BEFORE", await job_progress(c, job_files))
        uploads = []
        for e in [e for e in manifest if e['n'] in (6, 14)]:
            folder = SEED / f"{e['n']:02d}-{Path(e['catalog']).stem}"
            for ext in e['files'].get('en', []):
                uri = f"pau/seed/{STAMP}/{folder.name}.{ext}"
                try:
                    await call(lambda: c._request('POST', f'/files-api/v2/projects/{pid}/file',
                                     data=form({'fileUri': uri, 'fileType': FILE_TYPES[ext]}, folder / f'en.{ext}')))
                    uploads.append((e, folder, ext, uri))
                except RuntimeError as error:
                    print("UPLOAD FAILED", uri, error)
        print("UPLOADED", len(uploads))
        await asyncio.sleep(60)
        totals = {}
        for e, folder, ext, uri in uploads:
            for loc, smartling in LOCALES.items():
                if ext not in e['files'].get(loc, []):
                    continue
                try:
                    data = await call(lambda: c._request(
                        'POST', f'/files-api/v2/projects/{pid}/locales/{smartling}/file/import',
                        data=form({'fileUri': uri, 'fileType': FILE_TYPES[ext],
                                   'translationState': 'PUBLISHED', 'overwrite': 'false'}, folder / f'{loc}.{ext}')))
                    r = data.get('response', {}).get('data', {})
                    errors = r.get('translationImportErrors') or []
                    t = totals.setdefault(smartling, [0, 0])
                    t[0] += r.get('stringCount') or 0
                    t[1] += len(errors)
                    for err in errors:
                        print("  error", uri, smartling, json.dumps(err, ensure_ascii=False)[:600])
                except RuntimeError as error:
                    print("IMPORT FAILED", uri, smartling, error)
        print("IMPORTED strings/errors per locale", totals)
        for n in range(2):
            await asyncio.sleep(30)
            print("AFTER", n, await job_progress(c, job_files))

asyncio.run(main())
PY
echo done > status_message.txt
