#!/bin/bash
set -uo pipefail
python3 - "$1" <<'PY'
import asyncio, sys
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials
async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        for uri in ["pau/smartling-xcstrings-catalog-test-2/en.xcstrings", "release/macos/1.221.0/current/en.xliff"]:
            st = await c.get_file_status(uri)
            print("FILE", uri, "total", st.get("totalStringCount"), "uploaded", st.get("lastUploaded"))
            for i in st.get("items") or []:
                print("  ", i.get("localeId"), "completed", i.get("completedStringCount"))
asyncio.run(main())
PY
echo done > status_message.txt
