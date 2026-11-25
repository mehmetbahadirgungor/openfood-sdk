import asyncio
import json
import os
from pathlib import Path

import aiohttp

from sdk import Client, normalize_gtin, process_documents


HERE = Path(__file__).resolve().parent
FIXTURES = HERE.parents[1] / "fixtures"
BASE_URL = os.environ["BASE_URL"]


def fixture(name):
    return json.loads((FIXTURES / name).read_text(encoding="utf-8"))


def check(condition, message):
    if not condition:
        raise AssertionError(message)


async def main():
    check(normalize_gtin("036000291452") == "00036000291452", "valid GTIN was not normalized")
    check(normalize_gtin("036000291453") is None, "invalid GTIN check digit was accepted")
    expected = fixture("expected-apple.json")
    off_json = (FIXTURES / "off-apple.json").read_text(encoding="utf-8")
    usda_json = (FIXTURES / "usda-apple.json").read_text(encoding="utf-8")
    expected_off_usda = [group for group in expected["groups"] if group["gtin"] is not None]
    check(process_documents(off_json, usda_json) == expected_off_usda,
          "processing-only result differs from golden fixture")
    orchard_foods = fixture("custom-apple.json")
    async with Client(BASE_URL, timeout_ms=3000, cache_ttl_ms=30000) as client:
        async def orchard(_query):
            await asyncio.sleep(0)
            return orchard_foods

        check(client.register("orchard", orchard), "custom provider registration failed")
        check(not client.register("orchard", orchard), "duplicate provider id was accepted")
        result = await client.search("apple")
        check(result.groups == expected["groups"], "normalized output differs from golden fixture")
        check([item.as_dict() for item in result.providers] == expected["providers"], "provider status differs from golden fixture")
        check(not result.cache_hit, "first result must be a cache miss")

        async with aiohttp.ClientSession() as session:
            counts_before = await (await session.get(f"{BASE_URL}/__stats")).json()
            hit = await client.search(" apple ")
            counts_after = await (await session.get(f"{BASE_URL}/__stats")).json()
        check(hit.cache_hit, "equivalent query did not hit cache")
        check(counts_before == counts_after, "cache hit issued HTTP requests")
        client.clear_cache()
        check(not (await client.search("apple")).cache_hit, "clear_cache did not invalidate cache")

        other = Client(BASE_URL, cache_ttl_ms=0)
        check(other.register("orchard", orchard), "provider id was not isolated between clients")
        check(other.remove("orchard"), "provider removal failed")
        check(not other.remove("orchard"), "removing a missing provider returned true")
        await other.close()

        async def pending_provider(_query):
            entered.set()
            await release.wait()
            return [{"providerId": "pending", "externalId": "old", "gtin": None,
                     "name": "Pending", "brands": [], "nutrients": {}}]

        entered, release = asyncio.Event(), asyncio.Event()
        check(client.register("pending", pending_provider), "pending provider registration failed")
        pending = asyncio.create_task(client.search("inflight", provider_ids=["pending"]))
        await asyncio.wait_for(entered.wait(), 1)
        check(client.remove("pending"), "in-flight provider removal failed")
        removed = await client.search("after-remove", provider_ids=["pending"])
        check(removed.groups == [] and removed.providers == [], "new query targeted a removed provider")
        release.set()
        completed = await pending
        check(completed.groups[0]["foods"][0]["name"] == "Pending", "removal cancelled an in-flight provider")

        async def timed_out(_query):
            await asyncio.sleep(0.2)
            return []

        check(client.register("timed", timed_out), "timeout provider registration failed")
        timeout_result = await client.search("timeout-custom", provider_ids=["timed"], timeout_ms=20)
        check(timeout_result.providers[0].error["code"] == "timeout", "timeout was not a typed provider error")
        http_timeout = await client.search("timeout", provider_ids=["off"], timeout_ms=20, use_cache=False)
        check(http_timeout.providers[0].error["code"] == "timeout", "HTTP timeout was not a typed provider error")
        client.remove("timed")

        async def broken(_query):
            raise ValueError("custom provider exploded")

        check(client.register("broken", broken), "error provider registration failed")
        error_result = await client.search("error-custom", provider_ids=["broken"])
        check(error_result.providers[0].error["code"] == "provider", "custom exception was not typed")
        client.remove("broken")

        async def cancellable(_query):
            cancel_entered.set()
            try:
                await asyncio.Future()
            finally:
                cancel_stopped.set()

        cancel_entered, cancel_stopped = asyncio.Event(), asyncio.Event()
        check(client.register("cancel", cancellable), "cancellation provider registration failed")
        task = asyncio.create_task(client.search("cancel", provider_ids=["cancel"], timeout_ms=3000))
        await asyncio.wait_for(cancel_entered.wait(), 1)
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass
        else:
            raise AssertionError("cancelled search returned a result")
        await asyncio.wait_for(cancel_stopped.wait(), 1)

        partial = await client.search("unavailable", provider_ids=["off", "usda"], use_cache=False)
        by_id = {item.provider_id: item for item in partial.providers}
        check(by_id["off"].error["code"] == "http", "HTTP failure was not typed")
        check(by_id["usda"].status == "success", "successful provider was lost after a sibling error")
        malformed = await client.search("malformed", provider_ids=["off"], use_cache=False)
        check(malformed.providers[0].error["code"] == "parse", "malformed JSON was not typed")

        simultaneous = await asyncio.gather(*(
            client.search(f"parallel-{index}", provider_ids=["off", "usda"], use_cache=False)
            for index in range(8)
        ))
        check(all(len(item.groups) == 1 and len(item.groups[0]["foods"]) == 2 for item in simultaneous),
              "concurrent query output differed")

    print("PASS Architecture B Python contract")


if __name__ == "__main__":
    asyncio.run(main())
