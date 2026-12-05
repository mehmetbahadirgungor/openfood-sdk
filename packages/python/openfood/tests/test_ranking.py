import asyncio
import contextvars
import gc
from dataclasses import replace
from itertools import repeat
import unittest
import weakref

from openfood import (
    CancellationToken,
    DataProfile,
    ErrorCode,
    OpenFoodClient,
    QueryOptions,
    RankingStrategy,
    SdkError,
)
from test_client import Pantry


CUSTOM = QueryOptions(ranking=RankingStrategy.CUSTOM, profile=DataProfile.BASIC)


class Source(Pantry):
    def __init__(self, id):
        self.id = id

    def food(self, id):
        return replace(super().food(id), description="Excluded by basic profile")


class RankingTests(unittest.IsolatedAsyncioTestCase):
    async def test_async_ranking_projects_and_scores_pages_before_grouping(self):
        context = contextvars.ContextVar("ranking_fixture")
        context.set("initiating context")
        expected_loop = asyncio.get_running_loop()
        queries = []

        async def rank(request):
            self.assertIs(asyncio.get_running_loop(), expected_loop)
            self.assertEqual(context.get(), "initiating context")
            self.assertFalse(request.cancellation.is_cancelled)
            queries.append(request.query)
            await asyncio.sleep(0)
            scores = {1: -(1 << 63), 9: (1 << 63) - 1}
            self.assertTrue(
                all(
                    candidate.food.description is None
                    for candidate in request.candidates
                )
            )
            return [scores[candidate.priority] for candidate in request.candidates]

        providers = [Source("a"), Source("b")]
        async with OpenFoodClient(providers=providers, ranker=rank) as client:
            client.set_provider_priority("a", 1)
            client.set_provider_priority("b", 9)
            first = await client.search("oats", options=CUSTOM)
            second = await first.next_page()
            barcode = await client.get_by_barcode("036000291452", options=CUSTOM)
            for result in (first, second, barcode):
                self.assertEqual(len(result.items), 1)
                self.assertEqual(result.items[0].primary.identity.provider_id, "b")
                self.assertEqual(
                    result.items[0].alternatives[0].identity.provider_id, "a"
                )
            await client.search("oats")
        self.assertEqual(queries, ["oats", "oats", ""])

    async def test_sync_scores_and_failure_mapping(self):
        class TypedError(SdkError):
            def to_dict(self):
                raise SystemExit("private ranking value")

        def rank(request):
            if request.query == "count":
                return repeat(1)
            if request.query == "overflow":
                return [1 << 63]
            if request.query == "boolean":
                return [True]
            if request.query == "typed":
                raise TypedError(ErrorCode.AUTHENTICATION)
            if request.query == "exception":
                raise SystemExit("private ranking value")
            return iter((42,))

        async with OpenFoodClient(providers=[Pantry()], ranker=rank) as client:
            self.assertEqual(
                len((await client.search("oats", options=CUSTOM)).items), 1
            )
            for query, code in (
                ("count", ErrorCode.PARSE),
                ("overflow", ErrorCode.PARSE),
                ("boolean", ErrorCode.PARSE),
                ("typed", ErrorCode.AUTHENTICATION),
                ("exception", ErrorCode.PARSE),
            ):
                with self.subTest(query=query), self.assertRaises(SdkError) as raised:
                    await client.search(query, options=CUSTOM)
                self.assertEqual(raised.exception.code, code)
                self.assertNotIn("private ranking value", str(raised.exception))

    async def test_explicit_cancellation_and_close_interrupt_ranker(self):
        for close in (False, True):
            with self.subTest(close=close):
                started = asyncio.Event()
                stopped = asyncio.Event()

                async def rank(request):
                    started.set()
                    try:
                        await asyncio.Future()
                    finally:
                        self.assertTrue(request.cancellation.is_cancelled)
                        stopped.set()

                token = CancellationToken()
                async with OpenFoodClient(providers=[Pantry()], ranker=rank) as client:
                    pending = asyncio.create_task(
                        client.search("oats", options=CUSTOM, cancellation=token)
                    )
                    await asyncio.wait_for(started.wait(), 5)
                    if close:
                        await asyncio.wait_for(client.close(), 5)
                    else:
                        token.cancel()
                    with self.assertRaises(SdkError) as raised:
                        await asyncio.wait_for(pending, 5)
                    self.assertEqual(raised.exception.code, ErrorCode.CANCELLED)
                    await asyncio.wait_for(stopped.wait(), 5)

    async def test_page_retains_ranker_and_unreachable_ranker_cycle_collects(self):
        class Ranker:
            page = None

            def __call__(self, request):
                return [0] * len(request.candidates)

        rank = Ranker()
        client = OpenFoodClient(providers=[Pantry()], ranker=rank)
        page = await client.search("oats", options=CUSTOM)
        rank.page = page
        reference = weakref.ref(rank)
        del client, rank
        gc.collect()
        next_page = await page.next_page()
        self.assertEqual(next_page.items[0].primary.name, "Oats 002")
        del page, next_page
        await asyncio.sleep(0)
        gc.collect()
        self.assertIsNone(reference())
