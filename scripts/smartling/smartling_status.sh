#!/bin/bash
set -uo pipefail
JOB="$1" python3 - <<'PY'
import asyncio, json, os, plistlib, sys, time
from pathlib import Path
import aiohttp
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials
import string_catalogs as sc

JOB = os.environ["JOB"]
STAMP = time.strftime('%m%d-%H%M%S')
CATALOG = Path('macOS/DuckDuckGo/Localization/Localizable.xcstrings')
LOCALES = {'en': None, 'de': 'de-DE', 'es': 'es-ES', 'fr': 'fr-FR', 'it': 'it-IT', 'nl': 'nl-NL', 'pl': 'pl-PL', 'pt': 'pt-PT', 'ru': 'ru-RU'}


def esc(s):
    return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')


def seed(locale):
    strings, dicts = {}, {}
    for key, entry in sc.load(CATALOG)['strings'].items():
        loc = entry.get('localizations', {}).get(locale)
        if not loc or 'substitutions' not in loc or (locale != 'en' and not sc.is_translated(loc)):
            continue
        strings[key] = loc['stringUnit']['value']
        forms = sc.PLURAL_FORMS[locale]
        for name, sub in loc['substitutions'].items():
            cases = sub['variations']['plural']
            plural = {'NSStringFormatSpecTypeKey': 'NSStringPluralRuleType',
                      'NSStringFormatValueTypeKey': sub.get('formatSpecifier', 'd')}
            plural.update({form: case['stringUnit']['value'] for form, case in cases.items() if form in forms})
            dicts[f'{key} - {name}'] = {'NSStringLocalizedFormatKey': '%#@value@', 'value': plural}
    return (''.join(f'"{esc(k)}" = "{esc(v)}";\n' for k, v in strings.items()).encode(), plistlib.dumps(dicts), sorted(dicts))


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
            await asyncio.sleep(1.2)
            return result
        except RuntimeError as error:
            if '429' not in str(error) or attempt == 9:
                raise
            await asyncio.sleep(min(60, 5 * 2 ** attempt))


async def progress(c, uri):
    st = await call(lambda: c.get_file_status(uri))
    return {i['localeId']: i.get('completedStringCount') for i in st.get('items', [])}


async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        job_uri = next(u for u in await call(lambda: c.get_job_files(JOB)) if u.endswith(CATALOG.as_posix().replace('/', '~')))
        print("BEFORE", await progress(c, job_uri))
        en_strings, en_dicts, names = seed('en')
        print("SUBSTITUTIONS", names)
        uris = {}
        for ext, content, ftype in (('strings', en_strings, 'ios'), ('stringsdict', en_dicts, 'stringsdict')):
            uris[ext] = f"pau/seed/{STAMP}/substitutions.{ext}"
            await call(lambda: c._request('POST', f'/files-api/v2/projects/{pid}/file',
                                          data=form({'fileUri': uris[ext], 'fileType': ftype, 'smartling.placeholder_format': 'NONE'}, f'en.{ext}', content)))
        await asyncio.sleep(45)
        items = (await call(lambda: c._request('GET', f'/strings-api/v2/projects/{pid}/source-strings',
                                               params={'fileUri': uris['stringsdict'], 'limit': '50'})))['response']['data']['items']
        for it in items[:12]:
            print("SEED VARIANT", it.get('stringVariant'), "|", it.get('parsedStringText'), "|", it['hashcode'])
        for locale, smartling in LOCALES.items():
            if smartling is None:
                continue
            strings, dicts, _ = seed(locale)
            for ext, content, ftype in (('strings', strings, 'ios'), ('stringsdict', dicts, 'stringsdict')):
                data = await call(lambda: c._request(
                    'POST', f'/files-api/v2/projects/{pid}/locales/{smartling}/file/import',
                    data=form({'fileUri': uris[ext], 'fileType': ftype, 'translationState': 'PUBLISHED', 'overwrite': 'false', 'smartling.placeholder_format': 'NONE'},
                              f'{locale}.{ext}', content)))
                r = data.get('response', {}).get('data', {})
                errors = r.get('translationImportErrors') or []
                print("IMPORT", smartling, ext, "strings", r.get('stringCount'), "errors", len(errors))
                for err in errors[:3]:
                    print("  error", json.dumps(err, ensure_ascii=False)[:400])
        for n in range(3):
            await asyncio.sleep(30)
            print("AFTER", n, await progress(c, job_uri))

asyncio.run(main())
PY
echo done > status_message.txt
