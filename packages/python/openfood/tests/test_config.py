import asyncio
import os
import struct
import subprocess
import sys
import unittest
from datetime import timedelta
from pathlib import Path

from openfood import (
    CacheConfig,
    CircuitBreakerConfig,
    ClientConfig,
    ErrorCode,
    FallbackConfig,
    FallbackTrigger,
    Food,
    FoodIdentity,
    FoodProvider,
    InvalidRequestReason,
    LocalizationCapabilities,
    LogLevel,
    NativeProvider,
    OpenFoodClient,
    Provenance,
    ProviderCapabilities,
    ProviderConfig,
    ProviderRestrictions,
    ProviderSearchPage,
    QueryOptions,
    RateLimit,
    ResilienceConfig,
    RetryConfig,
    SdkError,
)


class Pantry(FoodProvider):
    capabilities = ProviderCapabilities(
        id_lookup=True,
        localization=LocalizationCapabilities(language=True, country=True),
        restrictions=ProviderRestrictions(allow_caching=True),
    )

    def __init__(self, id="pantry"):
        self.id = id
        self.lookups = []
        self.failure = None

    async def get_by_id(self, external_id, options):
        self.lookups.append((external_id, options.query))
        if self.failure is not None:
            raise SdkError(self.failure)
        return Food(
            identity=FoodIdentity(provider_id=self.id, external_id=external_id),
            name="Oats",
            provenance=Provenance(retrieved_at="2026-01-01T00:00:00Z"),
        )


class ConfigurationTests(unittest.IsolatedAsyncioTestCase):
    def test_diagnostics_respect_each_clients_level_and_redact_request_values(self):
        code = """
import asyncio
import sys
from openfood import ClientConfig, ErrorCode, FoodProvider, LogLevel, OpenFoodClient, ProviderCapabilities, SdkError

class Pantry(FoodProvider):
    capabilities = ProviderCapabilities(id_lookup=True)

    def __init__(self, provider_id):
        self.id = provider_id

    async def get_by_id(self, external_id, options):
        raise SdkError(ErrorCode.AUTHENTICATION)

async def lookup(provider_id, level):
    async with OpenFoodClient(config=ClientConfig(log_level=level), providers=[Pantry(provider_id)]) as client:
        await client.get_by_id('private-record-value', provider=provider_id)

async def main():
    await asyncio.gather(lookup('audible', LogLevel.DEBUG), lookup('quiet', LogLevel.NONE))

asyncio.run(main())
"""
        run = subprocess.run(
            [sys.executable, "-c", code],
            capture_output=True,
            check=True,
            text=True,
            timeout=10,
        )
        self.assertIn("food provider selected", run.stderr)
        self.assertIn("food provider response could not be used", run.stderr)
        self.assertIn('provider="audible"', run.stderr)
        self.assertIn('code="authentication"', run.stderr)
        self.assertNotIn("quiet", run.stderr)
        self.assertNotIn("private-record-value", run.stderr)

    async def test_client_and_registration_options_apply_with_request_precedence(self):
        client_config = ClientConfig(
            defaults=QueryOptions(language="en", provider_priorities={"pantry": 5}),
            log_level=LogLevel.NONE,
        )
        async with OpenFoodClient(config=client_config) as client:
            pantry = Pantry()
            client.register_provider(
                pantry,
                config=ProviderConfig(
                    enabled=False,
                    priority=-2,
                    defaults=QueryOptions(language="tr", country="TR"),
                ),
            )
            info = client.get_provider("pantry")
            self.assertFalse(info.enabled)
            self.assertEqual(info.priority, -2)
            client.enable_provider("pantry")
            await client.get_by_id("one", provider="pantry")
            await client.get_by_id(
                "two", provider="pantry", options=QueryOptions(language="fr")
            )
            self.assertEqual(
                [(query.language, query.country) for _, query in pantry.lookups],
                [("tr", "TR"), ("fr", "TR")],
            )

        pantry = Pantry()
        async with OpenFoodClient(
            config=client_config,
            default_options=QueryOptions(language="de"),
            providers=[pantry],
        ) as client:
            await client.get_by_id("one", provider="pantry")
            self.assertEqual(pantry.lookups[0][1].language, "de")

    async def test_cache_capacity_bypass_invalidation_and_source_ttl(self):
        async with OpenFoodClient(
            config=ClientConfig(cache=CacheConfig(max_entries=1, ttl=timedelta(days=1)))
        ) as client:
            pantry = Pantry()
            client.register_provider(pantry)

            async def lookup(id, options=None):
                result = await client.get_by_id(id, provider="pantry", options=options)
                self.assertEqual(result.items[0].primary.identity.external_id, id)

            await lookup("one")
            await lookup("one")
            await lookup("two")
            await lookup("one")
            await lookup("one", QueryOptions(bypass_cache=True))
            client.clear_cache()
            await lookup("one")
            self.assertEqual(
                [id for id, _ in pantry.lookups], ["one", "two", "one", "one", "one"]
            )

            client.remove_provider("pantry")
            client.register_provider(
                pantry,
                config=ProviderConfig(
                    cache_ttl=timedelta(days=2), max_cache_ttl=timedelta()
                ),
            )
            await lookup("one")
            await lookup("one")
            self.assertEqual(len(pantry.lookups), 7)

        pantry = Pantry()
        async with OpenFoodClient(
            config=ClientConfig(cache=CacheConfig(enabled=False)), providers=[pantry]
        ) as client:
            for _ in range(2):
                await client.get_by_id("one", provider="pantry")
            self.assertEqual(len(pantry.lookups), 2)

    async def test_registration_resilience_inherits_client_retry_and_opens_circuit(
        self,
    ):
        client_config = ClientConfig(
            resilience=ResilienceConfig(
                retry=RetryConfig(
                    max_retries=1,
                    initial_backoff=timedelta(milliseconds=2),
                    max_backoff=timedelta(milliseconds=2),
                ),
            )
        )
        async with OpenFoodClient(config=client_config) as client:
            pantry = Pantry()
            pantry.failure = ErrorCode.PROVIDER_UNAVAILABLE
            client.register_provider(
                pantry,
                config=ProviderConfig(
                    resilience=ResilienceConfig(
                        timeout=timedelta(seconds=5),
                        circuit_breaker=CircuitBreakerConfig(
                            failure_threshold=1, cooldown=timedelta(minutes=1)
                        ),
                    )
                ),
            )
            first = await client.get_by_id("one", provider="pantry")
            self.assertEqual(
                first.provider_results[0].outcome.error.code,
                ErrorCode.PROVIDER_UNAVAILABLE,
            )
            self.assertEqual(len(pantry.lookups), 2)
            blocked = await client.get_by_id("two", provider="pantry")
            error = blocked.provider_results[0].outcome.error
            self.assertEqual(error.code, ErrorCode.PROVIDER_UNAVAILABLE)
            self.assertGreater(error.details.retry_after_millis, 0)
            self.assertEqual(len(pantry.lookups), 2)

    async def test_source_quota_remains_mandatory_with_a_larger_consumer_quota(self):
        window = timedelta(minutes=1)
        configuration = ClientConfig(
            resilience=ResilienceConfig(
                rate_limit=RateLimit(max_attempts=3, window=window)
            )
        )
        async with OpenFoodClient(config=configuration) as client:
            pantry = Pantry()
            client.register_provider(
                pantry,
                config=ProviderConfig(
                    quota=RateLimit(max_attempts=1, window=window),
                    resilience=ResilienceConfig(timeout=timedelta(seconds=3)),
                ),
            )
            first = await client.get_by_id("one", provider="pantry")
            self.assertEqual(first.items[0].primary.name, "Oats")
            limited = await client.get_by_id("two", provider="pantry")
            error = limited.provider_results[0].outcome.error
            self.assertEqual(error.code, ErrorCode.RATE_LIMIT)
            self.assertGreater(error.details.retry_after_millis, 0)
            self.assertEqual(len(pantry.lookups), 1)

    async def test_timeout_releases_pending_python_attempt(self):
        stopped = asyncio.Event()

        class Waiting(Pantry):
            async def get_by_id(self, external_id, options):
                try:
                    await asyncio.Future()
                finally:
                    stopped.set()

        async with OpenFoodClient(
            providers=[Waiting()],
            config=ClientConfig(
                resilience=ResilienceConfig(timeout=timedelta(milliseconds=200))
            ),
        ) as client:
            result = await client.get_by_id("one", provider="pantry")
            self.assertEqual(
                result.provider_results[0].outcome.error.code, ErrorCode.TIMEOUT
            )
            await asyncio.wait_for(stopped.wait(), 2)

    async def test_configured_concurrency_is_shared_by_provider_routes(self):
        active = 0

        class Searching(Pantry):
            capabilities = ProviderCapabilities(text_search=True)

            async def search(self, request, options):
                nonlocal active
                active += 1
                try:
                    if active > 1:
                        raise SdkError(ErrorCode.PARSE)
                    await asyncio.sleep(0.01)
                    return ProviderSearchPage((await self.get_by_id("one", options),))
                finally:
                    active -= 1

        async with OpenFoodClient(
            providers=[Searching("one"), Searching("two")],
            config=ClientConfig(max_concurrent_providers=1),
        ) as client:
            result = await client.search("oats")
            self.assertEqual(len(result.items), 2)

    async def test_configuration_range_is_checked_by_native_types(self):
        pointer_width = struct.calcsize("P") * 8
        invalid = (
            ClientConfig(max_concurrent_providers=0),
            ClientConfig(max_concurrent_providers=2**pointer_width),
            ClientConfig(cache=CacheConfig(max_entries=0)),
            ClientConfig(cache=CacheConfig(ttl=timedelta(microseconds=-1))),
            ClientConfig(resilience=ResilienceConfig(timeout=timedelta())),
            ClientConfig(resilience=ResilienceConfig(timeout=timedelta(days=2))),
            ClientConfig(
                resilience=ResilienceConfig(retry=RetryConfig(max_retries=-1))
            ),
            ClientConfig(
                resilience=ResilienceConfig(
                    circuit_breaker=CircuitBreakerConfig(failure_threshold=0)
                )
            ),
        )
        for config in invalid:
            with self.subTest(config=config), self.assertRaises(SdkError) as raised:
                OpenFoodClient(config=config)
            self.assertEqual(raised.exception.code, ErrorCode.INVALID_REQUEST)

        async with OpenFoodClient(
            config=ClientConfig(cache=CacheConfig(max_entries=2**pointer_width - 1))
        ) as client:
            pantry = Pantry()
            with self.assertRaises(SdkError) as raised:
                client.register_provider(
                    pantry,
                    config=ProviderConfig(defaults=QueryOptions(providers=("pantry",))),
                )
            self.assertEqual(
                raised.exception.details.invalid_request,
                InvalidRequestReason.INVALID_PROVIDER_DEFAULTS,
            )
            self.assertIsNone(client.get_provider("pantry"))
            client.register_provider(pantry)
            self.assertEqual(
                len((await client.get_by_id("one", provider="pantry")).items), 1
            )

    async def test_native_registration_config_keeps_installed_source_limits(self):
        library = os.environ.get("OPENFOOD_USDA_LIBRARY")
        if not library:
            self.skipTest("run the wheel smoke test with the native USDA library")
        usda = NativeProvider.from_library(
            "usda",
            Path(library),
            {"access": "proxy", "base_url": "https://127.0.0.1:9/fdc/v1"},
        )
        async with OpenFoodClient() as client:
            with self.assertRaises(SdkError) as raised:
                client.register_provider(
                    usda, config=ProviderConfig(max_cache_ttl=timedelta(days=1))
                )
            self.assertEqual(raised.exception.code, ErrorCode.INVALID_REQUEST)
            self.assertIsNone(client.get_provider("usda"))
            client.register_provider(
                usda, config=ProviderConfig(enabled=False, priority=9)
            )
            self.assertFalse(client.get_provider("usda").enabled)
            self.assertEqual(client.get_provider("usda").priority, 9)

    async def test_omitted_rate_limit_inherits_client_quota_and_fallback_routes(self):
        config = ClientConfig(
            cache=CacheConfig(enabled=False),
            resilience=ResilienceConfig(
                rate_limit=RateLimit(max_attempts=1, window=timedelta(minutes=1))
            ),
        )
        async with OpenFoodClient(config=config) as client:
            primary = Pantry("primary")
            primary.failure = ErrorCode.PROVIDER_UNAVAILABLE
            backup = Pantry("backup")
            client.register_provider(
                primary,
                config=ProviderConfig(
                    resilience=ResilienceConfig(timeout=timedelta(seconds=3))
                ),
            )
            client.register_provider(backup)

            # FR-028 fallback on get_by_barcode / search: test on Pantry supporting search
            client.register_provider(
                Pantry("rate_limited"),
                config=ProviderConfig(
                    resilience=ResilienceConfig(timeout=timedelta(seconds=3))
                ),
            )
            await client.get_by_id("one", provider="rate_limited")
            limited = await client.get_by_id("two", provider="rate_limited")
            self.assertEqual(
                limited.provider_results[0].outcome.error.code, ErrorCode.RATE_LIMIT
            )

        class SearchPantry(Pantry):
            capabilities = ProviderCapabilities(text_search=True, id_lookup=True)

            async def search(self, request, options):
                if self.failure is not None:
                    raise SdkError(self.failure)
                return ProviderSearchPage((await self.get_by_id("s1", options),))

        s1 = SearchPantry("s1")
        s1.failure = ErrorCode.PROVIDER_UNAVAILABLE
        s2 = SearchPantry("s2")
        async with OpenFoodClient(
            providers=[s1, s2],
            config=ClientConfig(
                cache=CacheConfig(enabled=False),
                resilience=ResilienceConfig(retry=RetryConfig(max_retries=0)),
            ),
        ) as fallback_client:
            routed = await fallback_client.search(
                "oats",
                options=QueryOptions(
                    providers=("s1",),
                    fallback=FallbackConfig(
                        enabled=True,
                        providers=("s2",),
                        triggers={FallbackTrigger.PROVIDER_UNAVAILABLE},
                    ),
                ),
            )
            self.assertEqual(routed.items[0].primary.identity.provider_id, "s2")
