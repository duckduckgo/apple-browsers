#!/bin/bash
script_dir=$(dirname "$(readlink -f "$0")")
mkdir -p "${script_dir}/assets/loc"
python3 - "${script_dir}/assets/loc/en.xcstrings" <<'PY'
import json, sys
sys.path.insert(0, 'scripts/smartling')
import string_catalogs as s
c = json.load(open('macOS/DuckDuckGo/Localization/Localizable.xcstrings'))
out = {'sourceLanguage': 'en', 'strings': {}, 'version': c.get('version', '1.0')}
for k, e in c['strings'].items():
    if e.get('shouldTranslate') is False:
        continue
    b = {'comment': e['comment']} if e.get('comment') else {}
    b['localizations'] = {'en': s.source_localization(e, k, 'en')}
    out['strings'][k] = b
open(sys.argv[1], 'w').write(s.dumps(out))
print(len(out['strings']), 'unprefixed strings')
PY
