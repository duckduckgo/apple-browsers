import os, sys, json, plistlib, re, shutil
from pathlib import Path
MAC = Path(os.environ['MAC_CHECKOUT'])
sys.path.insert(0, str(MAC / 'scripts/smartling')); import string_catalogs as sc
LOCALES = ['en', 'de', 'es', 'fr', 'it', 'nl', 'pl', 'pt', 'ru']
SPEC = re.compile(r'%(?:\d+\$)?[-+ #0.\d]*(?:ll|l|h|q|z)?([@dDiuUxXoOfFeEgGcCsSpaA])')

def esc(s): return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')

def plural_dict(cases, value_type):
    d = {'NSStringFormatSpecTypeKey': 'NSStringPluralRuleType', 'NSStringFormatValueTypeKey': value_type}
    for k, v in cases.items():
        d[k] = v['stringUnit']['value']
    return d

def convert(key, loc):
    if 'variations' in loc and 'plural' in loc['variations'] and 'substitutions' not in loc:
        cases = loc['variations']['plural']
        if not all('stringUnit' in c for c in cases.values()): return None, None
        m = SPEC.search(cases.get('other', next(iter(cases.values())))['stringUnit']['value'])
        return 'dict', {'NSStringLocalizedFormatKey': '%#@value@', 'value': plural_dict(cases, (m.group(1) if m else 'd'))}
    if 'stringUnit' in loc and 'variations' not in loc:
        if 'substitutions' not in loc:
            return 'strings', loc['stringUnit']['value']
        d = {'NSStringLocalizedFormatKey': loc['stringUnit']['value']}
        for name, sub in loc['substitutions'].items():
            cases = sub.get('variations', {}).get('plural')
            if not cases: return None, None
            d[name] = plural_dict(cases, sub.get('formatSpecifier', 'd').lstrip('l').lstrip('l') or 'd')
        return 'dict', d
    return None, None

def build(out):
    if out.exists(): shutil.rmtree(out)
    manifest = []
    for i, path in enumerate(sc.platform_catalogs(MAC, 'macOS')):
        cat = sc.load(MAC / path)
        src = sc.source_catalog(cat)['strings']
        if not src: continue
        table = Path(path).stem
        d_dir = out / f'{i:02d}-{table}'
        entry = {'n': i, 'catalog': path, 'files': {}}
        for locale in LOCALES:
            strings, dicts = {}, {}
            for key in src:
                if locale == 'en':
                    loc = src[key]['localizations']['en']
                else:
                    loc = cat['strings'][key].get('localizations', {}).get(locale)
                    if not loc or not sc.is_translated(loc): continue
                kind, value = convert(key, loc)
                if kind == 'strings': strings[key] = value
                elif kind == 'dict': dicts[key] = value
            exts = []
            if strings:
                d_dir.mkdir(parents=True, exist_ok=True)
                (d_dir / f'{locale}.strings').write_text(''.join(f'"{esc(k)}" = "{esc(v)}";\n' for k, v in strings.items()), encoding='utf-8'); exts.append('strings')
            if dicts:
                d_dir.mkdir(parents=True, exist_ok=True)
                (d_dir / f'{locale}.stringsdict').write_bytes(plistlib.dumps(dicts)); exts.append('stringsdict')
            if exts: entry['files'][locale] = exts
        manifest.append(entry)
    (out / 'manifest.json').write_text(json.dumps(manifest, indent=1))
    return manifest

if __name__ == '__main__':
    for e in build(Path(sys.argv[1])):
        print(e['n'], e['catalog'].split('/')[-1], {k: v for k, v in e['files'].items()}.get('en'), len(e['files']))
