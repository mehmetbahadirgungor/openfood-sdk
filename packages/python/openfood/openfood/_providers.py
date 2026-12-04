from __future__ import annotations

import asyncio
import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from . import _native
from ._models import (
    BatchItem,
    ErrorCode,
    Food,
    Gtin,
    ProviderCapabilities,
    QueryOptions,
    SearchFilters,
    SdkError,
)


class CancellationSignal:
    """Observe the lifetime of an admitted provider attempt."""

    def __init__(self, native: _native.CancellationToken) -> None:
        self._native_signal = native

    @property
    def is_cancelled(self) -> bool:
        return self._native_signal.is_cancelled

    async def when_cancelled(self) -> None:
        await self._native_signal.when_cancelled()


@dataclass(frozen=True, slots=True)
class ProviderRequestOptions:
    query: QueryOptions
    cancellation: CancellationSignal


@dataclass(frozen=True, slots=True)
class ProviderSearchRequest:
    query: str
    page_size: int
    cursor: str | None
    filters: SearchFilters


@dataclass(frozen=True, slots=True)
class ProviderSearchPage:
    foods: tuple[Food, ...] = ()
    total_count: int | None = None
    next_cursor: str | None = None
    partial_error: SdkError | None = None

    def __post_init__(self) -> None:
        object.__setattr__(self, "foods", tuple(self.foods))


@dataclass(frozen=True, slots=True)
class ProviderBarcodeResult:
    foods: tuple[Food, ...] = ()
    partial_error: SdkError | None = None

    def __post_init__(self) -> None:
        object.__setattr__(self, "foods", tuple(self.foods))


class FoodProvider:
    """Implement the asynchronous operations declared in capabilities."""

    id: str
    capabilities: ProviderCapabilities

    async def search(
        self, request: ProviderSearchRequest, options: ProviderRequestOptions
    ) -> ProviderSearchPage:
        raise SdkError(ErrorCode.UNSUPPORTED_OPERATION)

    async def get_by_barcode(
        self, barcode: Gtin, options: ProviderRequestOptions
    ) -> ProviderBarcodeResult:
        raise SdkError(ErrorCode.UNSUPPORTED_OPERATION)

    async def get_by_id(
        self, external_id: str, options: ProviderRequestOptions
    ) -> Food | None:
        raise SdkError(ErrorCode.UNSUPPORTED_OPERATION)

    async def get_batch(
        self, external_ids: tuple[str, ...], options: ProviderRequestOptions
    ) -> tuple[BatchItem, ...]:
        raise SdkError(ErrorCode.UNSUPPORTED_OPERATION)


@dataclass(frozen=True, slots=True)
class NativeProvider:
    """Register an independently installed native library trusted by the application."""

    id: str
    library_path: Path
    _configuration: str = field(repr=False)

    @classmethod
    def from_library(
        cls, id: str, library_path: Path, configuration: dict[str, Any]
    ) -> NativeProvider:
        return cls(id, Path(library_path), json.dumps(configuration))


class _HostProvider:
    def __init__(self, provider: FoodProvider) -> None:
        self.provider = provider

    async def __call__(self, packet_json: str, token: _native.CancellationToken) -> str:
        if token.is_cancelled:
            return self._failure(SdkError(ErrorCode.CANCELLED))
        cancelled = token.when_cancelled()
        work = asyncio.create_task(
            self._run_provider(packet_json, CancellationSignal(token))
        )
        try:
            await asyncio.wait((work, cancelled), return_when=asyncio.FIRST_COMPLETED)
            if token.is_cancelled:
                return self._failure(SdkError(ErrorCode.CANCELLED))
            return json.dumps(
                {"version": 1, "outcome": {"status": "success", "reply": work.result()}}
            )
        except SdkError as error:
            return self._failure(error)
        except asyncio.CancelledError:
            return self._failure(SdkError(ErrorCode.CANCELLED))
        except Exception:
            return self._failure(SdkError(ErrorCode.PARSE))
        finally:
            cancelled.cancel()
            if not work.done():
                work.cancel()
            work.add_done_callback(_observe_completion)

    @staticmethod
    def _failure(error: SdkError) -> str:
        return json.dumps(
            {"version": 1, "outcome": {"status": "failure", "error": error.to_dict()}}
        )

    async def _run_provider(
        self, packet_json: str, signal: CancellationSignal
    ) -> dict[str, Any]:
        if signal.is_cancelled:
            raise SdkError(ErrorCode.CANCELLED)
        try:
            return await self._dispatch(packet_json, signal)
        except (SystemExit, KeyboardInterrupt):
            # asyncio treats these as process signals when they escape a task.
            raise SdkError(ErrorCode.PARSE) from None

    async def _dispatch(
        self, packet_json: str, signal: CancellationSignal
    ) -> dict[str, Any]:
        packet = json.loads(packet_json)
        call = packet["call"]
        operation = call["operation"]
        options = packet["options"]
        projection = dict(options["projection"])
        projection.update(
            (key, value) for key, value in options.items() if key != "projection"
        )
        request_options = ProviderRequestOptions(
            QueryOptions.from_dict(projection), signal
        )
        reply: dict[str, Any] = {"operation": operation}
        if operation == "search":
            request = ProviderSearchRequest(
                query=call["query"],
                page_size=call["page_size"],
                cursor=call["cursor"],
                filters=SearchFilters.from_dict(call["filters"]),
            )
            result = await self.provider.search(request, request_options)
            reply.update(total_count=result.total_count, next_cursor=result.next_cursor)
        elif operation == "barcode":
            result = await self.provider.get_by_barcode(
                Gtin(call["gtin"]), request_options
            )
        elif operation == "id":
            food = await self.provider.get_by_id(call["external_id"], request_options)
            return dict(reply, food=None if food is None else food.to_dict())
        elif operation == "batch":
            items = await self.provider.get_batch(
                tuple(call["external_ids"]), request_options
            )
            return dict(reply, items=[item.to_dict() for item in items])
        else:
            raise SdkError(ErrorCode.UNSUPPORTED_OPERATION)
        return dict(
            reply,
            foods=[food.to_dict() for food in result.foods],
            partial_error=None
            if result.partial_error is None
            else result.partial_error.to_dict(),
        )


def _observe_completion(task: asyncio.Task[Any]) -> None:
    if not task.cancelled():
        task.exception()
