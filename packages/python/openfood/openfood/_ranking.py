from __future__ import annotations

import json
from collections.abc import Awaitable, Callable, Iterable
from dataclasses import dataclass
from inspect import isawaitable
from itertools import islice

from . import _native
from ._models import ErrorCode, Food, SdkError
from ._providers import CancellationSignal, _callback_error, _run_host_callback


@dataclass(frozen=True, slots=True)
class RankingCandidate:
    """A projected source record and its resolved provider priority."""

    food: Food
    priority: int


@dataclass(frozen=True, slots=True)
class RankingRequest:
    """Candidates before grouping, with an empty query for barcode lookups."""

    query: str
    candidates: tuple[RankingCandidate, ...]
    cancellation: CancellationSignal


FoodRanker = Callable[[RankingRequest], Iterable[int] | Awaitable[Iterable[int]]]


class _HostRanker:
    def __init__(self, ranker: FoodRanker) -> None:
        self.ranker = ranker

    async def __call__(self, request: str, token: _native.CancellationToken) -> str:
        async def score(signal: CancellationSignal) -> tuple[int, ...]:
            data = json.loads(request)
            candidates = tuple(
                RankingCandidate(Food.from_dict(item["food"]), item["priority"])
                for item in data["candidates"]
            )
            returned = self.ranker(RankingRequest(data["query"], candidates, signal))
            if isawaitable(returned):
                returned = await returned
            scores = tuple(islice(returned, len(candidates) + 1))
            if len(scores) != len(candidates) or any(
                type(score) is not int or not -(1 << 63) <= score < (1 << 63)
                for score in scores
            ):
                raise SdkError(ErrorCode.PARSE)
            return scores

        try:
            scores = await _run_host_callback(token, score)
        except SdkError as error:
            return json.dumps({"status": "failure", "error": _callback_error(error)})
        except Exception:
            return json.dumps(
                {"status": "failure", "error": SdkError(ErrorCode.PARSE).to_dict()}
            )
        return json.dumps({"status": "success", "scores": scores})
