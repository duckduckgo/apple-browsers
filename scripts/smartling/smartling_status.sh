#!/bin/bash
set -uo pipefail
python3 - <<'PY'
import asyncio, sys, json
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials
async def main():
    async with SmartlingClient(get_credentials(None)) as c:
        rid = await c.generate_cost_estimate("kgotdqis1vcp")
        for _ in range(60):
            if await c.get_estimate_status(rid) == 'COMPLETED': break
            await asyncio.sleep(5)
        r = await c.get_estimate_report(rid)
        print("PRICE", json.dumps(r.get("priceInformation")), "strings", r.get("totalStrings"), "weighted", r.get("totalWeightedWordCount"))
asyncio.run(main())
PY
echo done > status_message.txt
