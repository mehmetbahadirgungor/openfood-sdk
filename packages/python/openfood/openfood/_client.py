from __future__ import annotations

import asyncio
import json
from collections.abc import Awaitable, Callable, Iterable
from dataclasses import replace
from typing import Any, TypeVar

from . import _native
from ._config import ClientConfig, ProviderConfig, _config_json
from ._models import (
    BatchResult,
    ClientLifecycle,
    Food,
    LookupResult,
    Nutrition,
    NutritionSet,
    ProviderInfo,
    QueryOptions,
    SdkError,
    SearchResult,
    Unit,
)
from ._providers import CancellationSignal, FoodProvider, NativeProvider, _HostProvider
from ._ranking import FoodRanker, _HostRanker

_T = TypeVar("_T")


def _call_native(function: Callable[..., _T], *args: Any) -> _T:
    try:
        return function(*args)
    except _native.NativeError as error:
        raise SdkError.from_dict(json.loads(error.args[0])) from None


async def _await_native(function: Callable[..., Awaitable[_T]], *args: Any) -> _T:
    try:
        return await function(*args)
    except _native.NativeError as error:
        raise SdkError.from_dict(json.loads(error.args[0])) from None


class CancellationToken(CancellationSignal):
    """Requests cancellation of operations that use this token."""

    def __init__(self) -> None:
        super().__init__(_native.CancellationToken())

    def cancel(self) -> None:
        self._native_signal.cancel()


def _signal(token: CancellationToken | None) -> _native.CancellationToken | None:
    return None if token is None else token._native_signal


def _options(options: QueryOptions | None) -> str | None:
    return None if options is None else json.dumps(options.to_dict())


def _page_result(
    page: _native.SearchPage, default_cancellation: CancellationToken | None
) -> SearchResult:
    data = json.loads(_call_native(lambda: page.result_json))
    if not data["has_next_page"]:
        return SearchResult.from_dict(data)

    async def next_page(
        cancellation: CancellationToken | None = None,
    ) -> SearchResult | None:
        effective = default_cancellation if cancellation is None else cancellation
        result = await _await_native(page.next_page, _signal(effective))
        return None if result is None else _page_result(result, effective)

    return SearchResult.from_dict(data, next_page=next_page)


class OpenFoodClient:
    """An independent asynchronous registry and retrieval client."""

    def __init__(
        self,
        *,
        providers: Iterable[FoodProvider | NativeProvider] = (),
        default_options: QueryOptions | None = None,
        config: ClientConfig | None = None,
        ranker: FoodRanker | None = None,
    ) -> None:
        if default_options is not None:
            config = replace(config or ClientConfig(), defaults=default_options)
        host_ranker = None if ranker is None else _HostRanker(ranker)
        self._client = _call_native(_native.Client, _config_json(config), host_ranker)
        registered: list[str] = []
        try:
            for provider in providers:
                self.register_provider(provider)
                registered.append(provider.id)
        except BaseException:
            for provider_id in reversed(registered):
                try:
                    self._client.remove_provider(provider_id)
                except Exception:
                    pass
            raise

    @property
    def lifecycle(self) -> ClientLifecycle:
        return ClientLifecycle(self._client.lifecycle)

    @property
    def providers(self) -> tuple[ProviderInfo, ...]:
        return tuple(
            ProviderInfo.from_dict(info)
            for info in json.loads(_call_native(self._client.providers_json))
        )

    def get_provider(self, id: str) -> ProviderInfo | None:
        info = _call_native(self._client.get_provider_json, id)
        return None if info is None else ProviderInfo.from_dict(json.loads(info))

    def register_provider(
        self,
        provider: FoodProvider | NativeProvider,
        *,
        config: ProviderConfig | None = None,
    ) -> None:
        policy = _config_json(config)
        if isinstance(provider, NativeProvider):
            _call_native(
                self._client.register_native,
                provider.id,
                provider.library_path,
                provider._configuration,
                policy,
            )
        else:
            _call_native(
                self._client.register_provider,
                provider.id,
                json.dumps(provider.capabilities.to_dict()),
                _HostProvider(provider),
                policy,
            )

    def remove_provider(self, id: str) -> None:
        _call_native(self._client.remove_provider, id)

    def enable_provider(self, id: str) -> None:
        _call_native(self._client.enable_provider, id)

    def disable_provider(self, id: str) -> None:
        _call_native(self._client.disable_provider, id)

    def set_provider_priority(self, id: str, priority: int) -> None:
        _call_native(self._client.set_provider_priority, id, priority)

    def clear_cache(self) -> None:
        _call_native(self._client.clear_cache)

    async def search(
        self,
        query: str,
        *,
        options: QueryOptions | None = None,
        cancellation: CancellationToken | None = None,
    ) -> SearchResult:
        page = await _await_native(
            self._client.search, query, _options(options), _signal(cancellation)
        )
        return _page_result(page, cancellation)

    async def get_by_barcode(
        self,
        barcode: str,
        *,
        options: QueryOptions | None = None,
        cancellation: CancellationToken | None = None,
    ) -> LookupResult:
        result = await _await_native(
            self._client.get_by_barcode,
            barcode,
            _options(options),
            _signal(cancellation),
        )
        return LookupResult.from_dict(json.loads(result))

    async def get_by_id(
        self,
        external_id: str,
        *,
        provider: str,
        options: QueryOptions | None = None,
        cancellation: CancellationToken | None = None,
    ) -> LookupResult:
        result = await _await_native(
            self._client.get_by_id,
            provider,
            external_id,
            _options(options),
            _signal(cancellation),
        )
        return LookupResult.from_dict(json.loads(result))

    async def get_batch(
        self,
        external_ids: Iterable[str],
        *,
        provider: str,
        options: QueryOptions | None = None,
        cancellation: CancellationToken | None = None,
    ) -> BatchResult:
        result = await _await_native(
            self._client.get_batch,
            provider,
            list(external_ids),
            _options(options),
            _signal(cancellation),
        )
        return BatchResult.from_dict(json.loads(result))

    async def close(self) -> None:
        await asyncio.shield(_await_native(self._client.close))

    async def __aenter__(self) -> OpenFoodClient:
        return self

    async def __aexit__(self, *exc: object) -> None:
        await self.close()


def normalize_food_json(text: str) -> Food:
    """Validate canonical food JSON through the shared model."""
    return Food.from_dict(json.loads(_call_native(_native.normalize_food_json, text)))


def convert_unit(amount: float, source: Unit, target: Unit) -> float:
    return _call_native(_native.convert_unit, amount, source, target)


def calculate_nutrition(
    nutrition: Nutrition, amount: float, unit: Unit
) -> NutritionSet:
    result = _call_native(
        _native.calculate_nutrition, json.dumps(nutrition.to_dict()), amount, unit
    )
    return NutritionSet.from_dict(json.loads(result))
