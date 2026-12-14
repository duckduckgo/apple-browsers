#!/usr/bin/env python3
"""Test-only: read-only Smartling facts about the catalog test job."""
import asyncio, json, sys
sys.path.insert(0, 'scripts/smartling')
from localization_tool import SmartlingClient, get_credentials

JOB = sys.argv[1]
URIS = sys.argv[2:]

async def main():
    async with SmartlingClient(get_credentials(None)) as client:
        for uri in []:
            try:
                status = await client.get_file_status(uri)
                print(f"FILE {uri}: total={status.get('totalStringCount')} words={status.get('totalWordCount')} lastUploaded={status.get('lastUploaded')}")
                for item in status.get('items') or []:
                    print(f"  {item.get('localeId')}: completed={item.get('completedStringCount')} authorized={item.get('authorizedStringCount')} excluded={item.get('excludedStringCount')}")
            except Exception as error:
                print(f"FILE {uri}: error {error}")
        report_id = await client.generate_cost_estimate(JOB)
        for _ in range(60):
            if await client.get_estimate_status(report_id) == 'COMPLETED':
                break
            await asyncio.sleep(5)
        report = await client.get_estimate_report(report_id)
        print("PRICE " + json.dumps(report.get("priceInformation")))
        for loc in report.get("localeEstimates") or []:
            print("LOCALE", loc.get("localeId"), loc.get("totalWeightedWordCount"), json.dumps(loc.get("priceInformation")))

asyncio.run(main())
