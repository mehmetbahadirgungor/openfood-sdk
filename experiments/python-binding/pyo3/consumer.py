import asyncio
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier, get_ident
import gc
import shutil
import weakref

import openfood_poc_off as off
import openfood_poc_usda as usda
from openfood_poc_python import Client, ProviderError, SearchTimeout


async def expect(error_type, operation, message):
    try:
        await operation
    except error_type as error:
        assert message in str(error), error
    else:
        raise AssertionError(f"Expected {error_type.__name__}")


async def main():
    assert shutil.which("cargo") is None and shutil.which("rustc") is None
    first, second = Client(), Client()
    assert off.register(first)
    assert usda.register(first)
    assert off.register(second)
    assert await first.search("off", "apple", 5000) == "off:apple"
    assert await first.search("usda", "apple", 5000) == "usda:apple"
    assert first.remove("off")
    assert await second.search("off", "apple", 5000) == "off:apple"
    entered, release = asyncio.Event(), asyncio.Event()

    async def delayed(query):
        entered.set()
        await release.wait()
        return f"old:{query}"

    async def replacement(query):
        await asyncio.sleep(0)
        return f"new:{query}"

    reference = weakref.ref(delayed)
    assert first.register("test", delayed)
    assert not first.register("test", replacement)
    assert second.register("test", replacement)
    pending = first.search("test", "süt", 5000)
    await asyncio.wait_for(entered.wait(), 5)
    assert first.remove("test")
    del delayed
    await expect(ProviderError, first.search("test", "", 5000), "unknown provider")
    assert await second.search("test", "", 5000) == "new:"
    assert first.register("test", replacement)
    assert await asyncio.gather(*(first.search("test", str(i), 5000) for i in range(20))) == [
        f"new:{i}" for i in range(20)
    ]
    release.set()
    assert await pending == "old:süt"
    for _ in range(100):
        gc.collect()
        if reference() is None:
            break
        await asyncio.sleep(0.01)
    assert reference() is None

    async def broken(_):
        raise ValueError("provider exploded")

    assert first.register("broken", broken)
    await expect(ProviderError, first.search("broken", "", 5000), "provider exploded")

    entered, stopped = asyncio.Event(), asyncio.Event()

    async def cancellable(_):
        entered.set()
        try:
            await asyncio.Future()
        finally:
            stopped.set()

    assert first.register("slow", cancellable)
    pending = first.search("slow", "", 5000)
    await asyncio.wait_for(entered.wait(), 5)
    pending.cancel()
    try:
        await pending
    except asyncio.CancelledError:
        pass
    else:
        raise AssertionError("Expected asyncio cancellation")
    await asyncio.wait_for(stopped.wait(), 5)
    stopped.clear()
    await expect(SearchTimeout, first.search("slow", "", 100), "provider timed out")
    await asyncio.wait_for(stopped.wait(), 5)
    def cyclic_client():
        client = Client()

        async def callback(query):
            return await client.search("other", query, 5000)

        assert client.register("cycle", callback)
        return weakref.ref(client)

    cycle = cyclic_client()
    gc.collect()
    assert cycle() is None
    print("PASS PyO3 wheel: asyncio callbacks, registry lifecycle, typed errors, cancellation and timeout")


def test_threads():
    client = Client()
    barrier = Barrier(4, timeout=10)

    async def callback(query):
        await asyncio.sleep(0)
        return f"{get_ident()}:{query}"

    assert client.register("shared", callback)

    def worker(index):
        name = f"provider-{index}"
        assert client.register(name, callback)
        barrier.wait()

        async def probe():
            queries = [f"{index}-{attempt}" for attempt in range(8)]
            results = await asyncio.gather(*(
                client.search(name if attempt % 2 else "shared", query, 5000)
                for attempt, query in enumerate(queries)
            ))
            assert results == [f"{get_ident()}:{query}" for query in queries]

        asyncio.run(asyncio.wait_for(probe(), 10))
        assert client.remove(name)

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(worker, range(4), timeout=20))
    assert client.remove("shared")
    print("PASS PyO3 shared client across four OS threads with distinct asyncio loops")


if __name__ == "__main__":
    asyncio.run(asyncio.wait_for(main(), 20))
    test_threads()
