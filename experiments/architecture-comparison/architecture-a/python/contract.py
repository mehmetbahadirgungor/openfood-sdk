import asyncio
import json
import os
from pathlib import Path
from urllib.request import urlopen

from openfood_architecture_comparison_a import Client, normalize_gtin, process_documents


HERE = Path(__file__).resolve().parent
FIXTURES = Path(os.environ.get("FIXTURES_DIR", HERE.parents[1] / "fixtures"))
BASE_URL = os.environ["BASE_URL"]


def fixture(name):
    return json.loads((FIXTURES / name).read_text(encoding="utf-8"))


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def stats():
    with urlopen(f"{BASE_URL}/__stats", timeout=2) as response:
        return json.loads(response.read())


async def main():
    check(normalize_gtin("036000291452") == "00036000291452", "valid GTIN was not normalized")
    check(normalize_gtin("036000291453") is None, "invalid GTIN check digit was accepted")
    expected = fixture("expected-apple.json")
    processed = json.loads(process_documents(
        (FIXTURES / "off-apple.json").read_text(encoding="utf-8"),
        (FIXTURES / "usda-apple.json").read_text(encoding="utf-8"),
    ))
    expected_off_usda = [group for group in expected["groups"] if group["gtin"] is not None]
    check(processed == expected_off_usda, "processing-only result differs from golden fixture")
    orchard_foods = fixture("custom-apple.json")
    async with Client(BASE_URL, timeout_ms=3000, cache_ttl_ms=30000) as client:
        async def orchard(_query):
            await asyncio.sleep(0)
            return orchard_foods

        check(client.register("orchard", orchard), "custom provider registration failed")
        check(not client.register("orchard", orchard), "duplicate provider id was accepted")
        first = await client.search("apple")
        check(first["groups"] == expected["groups"], f"normalized output differs: {json.dumps(first, sort_keys=True)}")
        check(first["providers"] == expected["providers"], "provider status differs from golden fixture")
        check(first["cacheHit"] is False, "first result must be a cache miss")

        counts_before = await asyncio.to_thread(stats)
        hit = await client.search(" apple ")
        counts_after = await asyncio.to_thread(stats)
        check(hit["cacheHit"] is True, "equivalent query did not hit cache")
        check(counts_before == counts_after, "cache hit issued HTTP requests")
        client.clear_cache()
        check((await client.search("apple"))["cacheHit"] is False, "clear_cache did not invalidate cache")

        other = Client(BASE_URL, cache_ttl_ms=0)
        check(other.register("orchard", orchard), "provider registry leaked across clients")
        check(other.remove("orchard"), "provider removal failed")
        check(not other.remove("orchard"), "removing a missing provider returned true")

        entered, release = asyncio.Event(), asyncio.Event()

        async def pending_provider(_query):
            entered.set()
            await release.wait()
            return [{"providerId": "pending", "externalId": "old", "gtin": None,
                     "name": "Pending", "brands": [], "nutrients": {}}]

        check(client.register("pending", pending_provider), "pending provider registration failed")
        pending = asyncio.create_task(client.search("inflight", provider_ids=["pending"]))
        await asyncio.wait_for(entered.wait(), 1)
        check(client.remove("pending"), "in-flight provider removal failed")
        removed = await client.search("after-remove", provider_ids=["pending"])
        check(removed["groups"] == [] and removed["providers"] == [],
              "new query targeted a removed provider")
        release.set()
        completed = await pending
        check(completed["groups"][0]["foods"][0]["name"] == "Pending",
              "removal cancelled an in-flight provider")

        async def timed_out(_query):
            await asyncio.sleep(0.2)
            return []

        check(client.register("timed", timed_out), "timeout provider registration failed")
        timeout = await client.search("timeout-custom", provider_ids=["timed"], timeout_ms=20)
        check(timeout["providers"][0]["error"]["code"] == "timeout",
              "custom timeout was not typed")
        http_timeout = await client.search("timeout", provider_ids=["off"], timeout_ms=20, use_cache=False)
        check(http_timeout["providers"][0]["error"]["code"] == "timeout",
              "HTTP timeout was not typed")
        client.remove("timed")

        async def broken(_query):
            raise ValueError("custom provider exploded")

        check(client.register("broken", broken), "error provider registration failed")
        error = await client.search("error-custom", provider_ids=["broken"])
        check(error["providers"][0]["error"]["code"] == "provider",
              "custom exception was not typed")
        client.remove("broken")

        cancel_entered, cancel_stopped = asyncio.Event(), asyncio.Event()

        async def cancellable(_query):
            cancel_entered.set()
            try:
                await asyncio.Future()
            finally:
                cancel_stopped.set()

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
        statuses = {item["providerId"]: item for item in partial["providers"]}
        check(statuses["off"]["error"]["code"] == "http", "HTTP failure was not typed")
        check(statuses["usda"]["status"] == "success", "successful provider was lost")
        malformed = await client.search("malformed", provider_ids=["off"], use_cache=False)
        check(malformed["providers"][0]["error"]["code"] == "parse", "malformed JSON was not typed")
        parallel = await asyncio.gather(*(
            client.search(f"parallel-{index}", provider_ids=["off", "usda"], use_cache=False)
            for index in range(8)
        ))
        check(all(len(item["groups"]) == 1 and len(item["groups"][0]["foods"]) == 2 for item in parallel),
              "concurrent query output differed")

    print("PASS Architecture A Python contract")


if __name__ == "__main__":
    asyncio.run(main())
