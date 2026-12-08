import asyncio
import contextvars
import gc
import json
import os
import threading
import unittest
import weakref
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from openfood import (
    CancellationToken,
    ClientLifecycle,
    ErrorCode,
    Food,
    FoodIdentity,
    FoodProvider,
    Gtin,
    NativeProvider,
    Nutrition,
    NutritionBasis,
    NutritionSet,
    OpenFoodClient,
    Provenance,
    ProviderBarcodeResult,
    ProviderCapabilities,
    ProviderSearchPage,
    QueryOptions,
    SdkError,
    Unit,
    calculate_nutrition,
    convert_unit,
    normalize_food_json,
)
from openfood._providers import _HostProvider


class Pantry(FoodProvider):
    id = "pantry"
    capabilities = ProviderCapabilities(
        text_search=True,
        pagination=True,
        id_lookup=True,
        barcode_lookup=True,
    )

    def food(self, id):
        return Food(
            identity=FoodIdentity(
                provider_id=self.id, external_id=id, gtin=Gtin("036000291452")
            ),
            name=f"Oats {id}",
            provenance=Provenance(retrieved_at="2026-01-01T00:00:00Z"),
        )

    async def search(self, request, options):
        await asyncio.sleep(0)
        return ProviderSearchPage(
            (self.food(request.cursor or "001"),),
            total_count=(1 << 64) - 1,
            next_cursor="002" if request.cursor is None else None,
        )

    async def get_by_id(self, external_id, options):
        return None if external_id == "missing" else self.food(external_id)

    async def get_by_barcode(self, barcode, options):
        foods = (self.food("001"),) if barcode == Gtin("036000291452") else ()
        return ProviderBarcodeResult(foods)


class ClientTests(unittest.IsolatedAsyncioTestCase):
    async def test_search_pagination_lookup_and_exact_integer_counts(self):
        async with OpenFoodClient(providers=[Pantry()]) as client:
            first = await client.search("oats", options=QueryOptions(deduplicate=False))
            self.assertEqual(first.total_count, (1 << 64) - 1)
            self.assertEqual(first.items[0].primary.name, "Oats 001")
            second = await first.next_page()
            self.assertEqual(second.items[0].primary.name, "Oats 002")
            self.assertIsNone(await second.next_page())
            barcode = await client.get_by_barcode("036000291452")
            self.assertEqual(barcode.items[0].primary.gtin, "00036000291452")
            self.assertEqual(
                (await client.get_by_id("missing", provider="pantry")).items, ()
            )
            batch = await client.get_batch(["001", "missing", "001"], provider="pantry")
            self.assertEqual(
                [item.outcome.status.value for item in batch.items],
                ["found", "not_found", "found"],
            )
            client.set_provider_priority("pantry", 11)
            self.assertEqual(client.get_provider("pantry").priority, 11)
            client.disable_provider("pantry")
            self.assertFalse(client.get_provider("pantry").enabled)
            client.enable_provider("pantry")
            self.assertTrue(client.get_provider("pantry").enabled)
            self.assertEqual(convert_unit(2, Unit("kg"), Unit("g")), 2000)
            normalized = normalize_food_json(
                json.dumps(Pantry().food("norm").to_dict())
            )
            self.assertEqual(normalized.name, "Oats norm")
            scaled = calculate_nutrition(
                Nutrition(
                    (
                        NutritionSet(
                            amount=100,
                            unit=Unit.GRAM,
                            basis=NutritionBasis.STANDARD_AMOUNT,
                            nutrients={"protein": {"value": 10, "unit": "g"}},
                        ),
                    )
                ),
                50,
                Unit.GRAM,
            )
            self.assertEqual(scaled.protein.value, 5.0)
        self.assertEqual(client.lifecycle, ClientLifecycle.CLOSED)

    async def test_next_page_accepts_per_page_cancellation_and_partial_init_cleans_up(
        self,
    ):
        entered, released = asyncio.Event(), asyncio.Event()

        class PagedPantry(Pantry):
            async def search(self, request, options):
                if request.cursor == "002":
                    entered.set()
                    try:
                        await options.cancellation.when_cancelled
                    finally:
                        released.set()
                    raise SdkError(ErrorCode.CANCELLED)
                return await super().search(request, options)

        async with OpenFoodClient(providers=[PagedPantry()]) as client:
            first = await client.search("oats")
            page_token = CancellationToken()
            task = asyncio.create_task(first.next_page(cancellation=page_token))
            await asyncio.wait_for(entered.wait(), 5)
            page_token.cancel()
            with self.assertRaises(SdkError) as raised:
                await asyncio.wait_for(task, 5)
            self.assertEqual(raised.exception.code, ErrorCode.CANCELLED)
            await asyncio.wait_for(released.wait(), 5)

        first_provider = Pantry()
        second_provider = Pantry()
        ref = weakref.ref(first_provider)
        with self.assertRaises(SdkError) as duplicate:
            OpenFoodClient(providers=[first_provider, second_provider])
        self.assertEqual(duplicate.exception.code, ErrorCode.INVALID_REQUEST)
        del first_provider, second_provider
        gc.collect()
        self.assertIsNone(ref())

    async def test_removal_retains_in_flight_callback(self):
        entered, release = asyncio.Event(), asyncio.Event()

        class Waiting(Pantry):
            async def search(self, request, options):
                entered.set()
                await release.wait()
                return await super().search(request, options)

        async with OpenFoodClient(providers=[Waiting()]) as client:
            request = asyncio.create_task(client.search("oats"))
            await asyncio.wait_for(entered.wait(), 5)
            client.remove_provider("pantry")
            self.assertEqual(client.providers, ())
            release.set()
            self.assertEqual(
                (await asyncio.wait_for(request, 5)).items[0].primary.name, "Oats 001"
            )

    async def test_explicit_token_and_asyncio_task_cancel_python_provider(self):
        for use_token in (True, False):
            entered, stopped = asyncio.Event(), asyncio.Event()

            class Waiting(Pantry):
                async def search(self, request, options):
                    entered.set()
                    try:
                        await asyncio.Future()
                    finally:
                        stopped.set()

            async with OpenFoodClient(providers=[Waiting()]) as client:
                token = CancellationToken()
                running = asyncio.create_task(client.search("oats", cancellation=token))
                await asyncio.wait_for(entered.wait(), 5)
                if use_token:
                    token.cancel()
                    with self.assertRaises(SdkError) as error:
                        await asyncio.wait_for(running, 5)
                    self.assertEqual(error.exception.code, ErrorCode.CANCELLED)
                else:
                    running.cancel()
                    with self.assertRaises(asyncio.CancelledError):
                        await running
                await asyncio.wait_for(stopped.wait(), 5)

    async def test_unexpected_exception_is_sanitized(self):
        class Failing(Pantry):
            def __init__(self, kind):
                self.kind = kind

            async def search(self, request, options):
                raise self.kind("fixture private value")

        for kind in (RuntimeError, SystemExit, KeyboardInterrupt):
            async with OpenFoodClient(providers=[Failing(kind)]) as client:
                result = await client.search("oats")
                error = result.provider_results[0].outcome.error
                self.assertEqual(error.code, ErrorCode.PARSE)
                self.assertNotIn("fixture private value", str(error))

    async def test_callback_error_details_cannot_raise_outside_the_bridge(self):
        class PrivateError(SdkError):
            @property
            def details(self):
                raise SystemExit("fixture private value")

        class Failing(Pantry):
            async def search(self, request, options):
                raise PrivateError(ErrorCode.AUTHENTICATION)

        async with OpenFoodClient(providers=[Failing()]) as client:
            result = await client.search("oats")
            error = result.provider_results[0].outcome.error
            self.assertEqual(error.code, ErrorCode.PARSE)
            self.assertNotIn("fixture private value", str(error))

    async def test_cancelled_dispatch_never_starts_provider_work(self):
        class ScheduledCancellation:
            is_cancelled = False

            def when_cancelled(self):
                loop = asyncio.get_running_loop()
                result = loop.create_future()

                def cancel():
                    self.is_cancelled = True
                    result.set_result(None)

                loop.call_soon(cancel)
                return result

        class Counting(Pantry):
            calls = 0

            async def search(self, request, options):
                self.calls += 1
                return await super().search(request, options)

        provider = Counting()
        packet = json.dumps(
            {
                "version": 1,
                "call": {
                    "operation": "search",
                    "query": "oats",
                    "page_size": 1,
                    "cursor": None,
                    "filters": {},
                },
                "options": {"projection": {}},
            }
        )
        reply = json.loads(
            await _HostProvider(provider)(packet, ScheduledCancellation())
        )
        self.assertEqual(reply["outcome"]["error"]["code"], ErrorCode.CANCELLED.value)
        self.assertEqual(provider.calls, 0)

    async def test_live_continuation_keeps_owner_and_unreachable_page_cycle_collects(
        self,
    ):
        provider = Pantry()
        client = OpenFoodClient(providers=[provider])
        first = await client.search("oats")
        provider.page = first
        reference = weakref.ref(provider)
        del client, provider
        gc.collect()
        second = await first.next_page()
        self.assertEqual(second.items[0].primary.name, "Oats 002")
        del first, second
        await self.assert_provider_collected(reference)

    async def test_completed_terminal_page_future_does_not_keep_provider_alive(self):
        provider = Pantry()
        reference = weakref.ref(provider)
        client = OpenFoodClient(providers=[provider])
        first = await client._client.search("oats")
        provider.page = first
        completed = first.next_page()
        await completed
        del first, client, provider
        await self.assert_provider_collected(reference)
        self.assertFalse(json.loads(completed.result().result_json)["has_next_page"])
        self.assertIsNone(await completed.result().next_page())

    async def assert_provider_collected(self, reference):
        # The Rust runtime can release its completed future after asyncio resumes.
        loop = asyncio.get_running_loop()
        deadline = loop.time() + 2
        while reference() is not None and loop.time() < deadline:
            gc.collect()
            await asyncio.sleep(0.01)
        self.assertIsNone(reference())

    async def test_independent_installed_provider_libraries(self):
        off_library = os.environ.get("OPENFOOD_OFF_LIBRARY")
        usda_library = os.environ.get("OPENFOOD_USDA_LIBRARY")
        if not off_library or not usda_library:
            self.skipTest("run the wheel smoke test with both native libraries")
        off = NativeProvider.from_library(
            "off",
            Path(off_library),
            {
                "user_agent": "OpenFood fixture/0.1 (contact@example.invalid)",
                "endpoints": {
                    "product_base": "https://127.0.0.1:9",
                    "search_base": "https://127.0.0.1:9",
                },
            },
        )
        usda = NativeProvider.from_library(
            "usda",
            Path(usda_library),
            {
                "access": "proxy",
                "base_url": "https://127.0.0.1:9/fdc/v1",
            },
        )
        async with OpenFoodClient(providers=[off, usda]) as client:
            self.assertEqual(
                {provider.id for provider in client.providers}, {"off", "usda"}
            )
            for provider in ("off", "usda"):
                result = await client.get_by_id("fixture.invalid", provider=provider)
                self.assertEqual(
                    result.provider_results[0].outcome.error.code,
                    ErrorCode.INVALID_REQUEST,
                )


class OwnershipTests(unittest.TestCase):
    def test_client_provider_cycle_is_collectable(self):
        provider = Pantry()
        client = OpenFoodClient(providers=[provider])
        provider.client = client
        client_ref = weakref.ref(client)
        provider_ref = weakref.ref(provider)
        del client, provider
        gc.collect()
        self.assertIsNone(client_ref())
        self.assertIsNone(provider_ref())

    def test_callbacks_use_the_initiating_asyncio_loop_and_context(self):
        context = contextvars.ContextVar("openfood_fixture")

        class ContextPantry(Pantry):
            async def search(self, request, options):
                return ProviderSearchPage(
                    (self.food(f"{context.get()}:{threading.get_ident()}"),)
                )

        client = OpenFoodClient(providers=[ContextPantry()])

        def worker(label):
            async def call():
                context.set(label)
                result = await client.search(label)
                return result.items[
                    0
                ].primary.name, f"Oats {label}:{threading.get_ident()}"

            return asyncio.run(call())

        try:
            with ThreadPoolExecutor(max_workers=2) as workers:
                futures = [workers.submit(worker, label) for label in ("one", "two")]
                for future in futures:
                    actual, expected = future.result(timeout=5)
                    self.assertEqual(actual, expected)
        finally:
            asyncio.run(client.close())
