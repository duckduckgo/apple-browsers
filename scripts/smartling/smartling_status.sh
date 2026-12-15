#!/bin/bash
set -uo pipefail
git fetch --quiet --depth=1 origin pau/macos-xcstrings-smartling
git worktree add --quiet --detach /tmp/mac FETCH_HEAD
MAC_CHECKOUT=/tmp/mac python3 seed-gen/gen.py seed-all | tail -3
python3 - <<'PY'
import asyncio, json, re, sys, time
from pathlib import Path
import aiohttp
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

STAMP = time.strftime('%m%d-%H%M%S')
SEED = Path('seed-all')
LOCALES = {'de': 'de-DE', 'es': 'es-ES', 'fr': 'fr-FR', 'it': 'it-IT', 'nl': 'nl-NL', 'pl': 'pl-PL', 'pt': 'pt-PT', 'ru': 'ru-RU'}
KEYS = {
    'macOS/DuckDuckGo/Localization/Localizable.xcstrings':
        {'win-back.campaign.last-day.message.text', 'win-back.campaign.modal.message'},
    'macOS/LocalPackages/SubscriptionUI/Sources/SubscriptionUI/Resources/Localizable.xcstrings':
        {'win-back.campaign.logged-in.preferences.message'},
}
LINE = re.compile(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$')


def only(path, keys):
    lines = [line for line in path.read_text(encoding='utf-8').splitlines() if (m := LINE.match(line)) and m.group(1) in keys]
    return ''.join(f'{line}\n' for line in lines).encode('utf-8')


def form(fields, name, content):
    f = aiohttp.FormData()
    for k, v in fields.items():
        f.add_field(k, v)
    f.add_field('file', content, filename=name)
    return f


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


async def main():
    manifest = json.loads((SEED / 'manifest.json').read_text())
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        for e in manifest:
            keys = KEYS.get(e['catalog'])
            if not keys:
                continue
            folder = SEED / f"{e['n']:02d}-{Path(e['catalog']).stem}"
            uri = f"pau/seed/{STAMP}/{folder.name}-win-back.strings"
            english = only(folder / 'en.strings', keys)
            print("ENGLISH", uri, english.decode())
            await call(lambda: c._request('POST', f'/files-api/v2/projects/{pid}/file',
                                          data=form({'fileUri': uri, 'fileType': 'ios'}, 'en.strings', english)))
            await asyncio.sleep(30)
            for loc, smartling in LOCALES.items():
                content = only(folder / f'{loc}.strings', keys)
                data = await call(lambda: c._request(
                    'POST', f'/files-api/v2/projects/{pid}/locales/{smartling}/file/import',
                    data=form({'fileUri': uri, 'fileType': 'ios', 'translationState': 'PUBLISHED', 'overwrite': 'true'},
                              f'{loc}.strings', content)))
                r = data.get('response', {}).get('data', {})
                errors = r.get('translationImportErrors') or []
                print("IMPORT", folder.name, smartling, "strings", r.get('stringCount'), "errors", len(errors))
                for err in errors:
                    print("  error", json.dumps(err, ensure_ascii=False)[:400])
            await asyncio.sleep(20)
            for loc, smartling in LOCALES.items():
                text = await call(lambda: c.download_file(uri, smartling))
                print("NOW", smartling, text.decode('utf-8', 'replace').strip())

asyncio.run(main())
PY
echo done > status_message.txt
