#!/bin/bash
set -uo pipefail
JOB="$1" python3 - <<'PY'
import asyncio, json, os, sys
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

JOB = os.environ["JOB"]
KEYS = {'fire.dialog.history.count', 'omnibar.notification.trackers.blocked', 'aichat.character-count', 'import.summary.history.visits'}


async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        pid = c.creds.project_id
        uri = next(u for u in await c.get_job_files(JOB) if u.endswith('macOS~DuckDuckGo~Localization~Localizable.xcstrings'))
        offset = 0
        while True:
            data = await c._request('GET', f'/strings-api/v2/projects/{pid}/source-strings',
                                    params={'fileUri': uri, 'limit': '500', 'offset': str(offset)})
            items = data['response']['data'].get('items', [])
            for it in items:
                keys = [k.get('key') for k in it.get('keys', [])]
                if any(k and k.split(':')[0].split('/')[0] in KEYS or any(x in (k or '') for x in KEYS) for k in keys):
                    print("ITEM", json.dumps({k: it.get(k) for k in ('hashcode', 'keys', 'stringText', 'parsedStringText', 'stringVariant')}, ensure_ascii=False))
            offset += len(items)
            if len(items) < 500:
                break
        for uri2 in await c.get_job_files(JOB):
            pass

asyncio.run(main())
PY
echo done > status_message.txt
