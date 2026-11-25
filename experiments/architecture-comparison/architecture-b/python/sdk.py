"""Independent asyncio/aiohttp implementation used only for the comparison."""

import asyncio
import copy
import json
import time
from collections import OrderedDict
from dataclasses import dataclass
from typing import Awaitable, Callable

import aiohttp


RETRIEVED_AT = "2026-01-01T00:00:00Z"


@dataclass
class ProviderStatus:
    provider_id: str
    status: str
    error: dict | None = None

    def as_dict(self):
        return {"providerId": self.provider_id, "status": self.status, "error": self.error}


@dataclass
class SearchResult:
    groups: list[dict]
    providers: list[ProviderStatus]
    cache_hit: bool = False

    def as_dict(self):
        return {
            "groups": self.groups,
            "providers": [provider.as_dict() for provider in self.providers],
            "cacheHit": self.cache_hit,
        }


class ProviderFailure(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


class _Provider:
    def __init__(self, provider_id, callback=None, kind=None):
        self.provider_id = provider_id
        self.callback = callback
        self.kind = kind


def normalize_gtin(value):
    if not isinstance(value, str) or not value.isdigit() or len(value) not in {8, 12, 13, 14}:
        return None
    check = int(value[-1])
    total = sum(int(digit) * (3 if index % 2 == 0 else 1)
                for index, digit in enumerate(reversed(value[:-1])))
    if (10 - total % 10) % 10 != check:
        return None
    return value.zfill(14)


def _number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _nutrient(value, unit, basis="per_100g"):
    return {"value": value, "unit": unit, "basis": basis}


def parse_off(document):
    foods = []
    for product in document.get("products", []):
        nutrients = {}
        source = product.get("nutriments", {})
        aliases = {
            "energy-kcal_100g": ("energy", "kcal"),
            "proteins_100g": ("protein", "g"),
            "carbohydrates_100g": ("carbohydrate", "g"),
            "sugars_100g": ("sugars", "g"),
            "fat_100g": ("fat", "g"),
        }
        for source_key, (key, unit) in aliases.items():
            value = source.get(source_key)
            if _number(value):
                nutrients[key] = _nutrient(value, unit)
        foods.append({
            "providerId": "off",
            "externalId": str(product["code"]),
            "gtin": normalize_gtin(str(product["code"])),
            "name": product.get("product_name", ""),
            "brands": [part.strip() for part in product.get("brands", "").split(",") if part.strip()],
            "retrievedAt": RETRIEVED_AT,
            "nutrients": nutrients,
        })
    return foods


def parse_usda(document):
    aliases = {
        1008: ("energy", "kcal", {"kcal"}),
        1003: ("protein", "g", {"g"}),
        1005: ("carbohydrate", "g", {"g"}),
        2000: ("sugars", "g", {"g"}),
        1004: ("fat", "g", {"g"}),
    }
    foods = []
    for record in document.get("foods", []):
        nutrients = {}
        for item in record.get("foodNutrients", []):
            mapping = aliases.get(item.get("nutrientId"))
            value = item.get("value")
            if mapping and item.get("unitName") in mapping[2] and _number(value):
                nutrients[mapping[0]] = _nutrient(value, mapping[1])
        foods.append({
            "providerId": "usda",
            "externalId": str(record["fdcId"]),
            "gtin": normalize_gtin(str(record["gtinUpc"])) if record.get("gtinUpc") else None,
            "name": record.get("description", ""),
            "brands": [],
            "retrievedAt": RETRIEVED_AT,
            "nutrients": nutrients,
        })
    return foods


def parse_custom(foods, provider_id):
    result = []
    for item in foods:
        if item.get("providerId") != provider_id:
            raise ProviderFailure("provider", "custom provider returned a mismatched provider id")
        result.append({
            "providerId": provider_id,
            "externalId": str(item["externalId"]),
            "gtin": normalize_gtin(item.get("gtin")) if item.get("gtin") else None,
            "name": item["name"],
            "brands": list(item.get("brands", [])),
            "retrievedAt": RETRIEVED_AT,
            "nutrients": copy.deepcopy(item.get("nutrients", {})),
        })
    return result


def aggregate(foods):
    groups = {}
    for food in foods:
        gtin = food["gtin"]
        key = f"gtin:{gtin}" if gtin else f"source:{food['providerId']}:{food['externalId']}"
        group = groups.setdefault(key, {"key": key, "gtin": gtin, "foods": []})
        group["foods"].append(food)
    for group in groups.values():
        group["foods"].sort(key=lambda food: (food["providerId"], food["externalId"]))
    return [groups[key] for key in sorted(groups)]


def process_documents(off_json, usda_json):
    return aggregate(parse_off(json.loads(off_json)) + parse_usda(json.loads(usda_json)))


class Client:
    def __init__(self, base_url, timeout_ms=1000, cache_ttl_ms=1000, cache_capacity=128):
        self.base_url = base_url.rstrip("/")
        self.timeout_ms = timeout_ms
        self.cache_ttl_ms = cache_ttl_ms
        self.cache_capacity = cache_capacity
        self.providers = {
            "off": _Provider("off", kind="off"),
            "usda": _Provider("usda", kind="usda"),
        }
        self._cache = OrderedDict()
        self._session = None

    async def __aenter__(self):
        self._session = aiohttp.ClientSession()
        return self

    async def __aexit__(self, *_args):
        await self.close()

    async def close(self):
        if self._session is not None:
            await self._session.close()
            self._session = None

    def register(self, provider_id: str, callback: Callable[[str], Awaitable[list[dict]]]):
        if not provider_id or provider_id in self.providers:
            return False
        self.providers[provider_id] = _Provider(provider_id, callback=callback)
        return True

    def remove(self, provider_id: str):
        return self.providers.pop(provider_id, None) is not None

    def clear_cache(self):
        self._cache.clear()

    async def _fetch(self, provider_id, query):
        timeout = aiohttp.ClientTimeout(total=self.timeout_ms / 1000)
        async with self._session.get(
            f"{self.base_url}/{provider_id}", params={"query": query}, timeout=timeout
        ) as response:
            if response.status < 200 or response.status >= 300:
                raise ProviderFailure("http", f"HTTP {response.status}")
            try:
                return await response.json()
            except (aiohttp.ContentTypeError, json.JSONDecodeError) as error:
                raise ProviderFailure("parse", "invalid JSON response") from error

    async def _run_provider(self, provider, query, timeout_ms):
        try:
            async def invoke():
                if provider.kind:
                    document = await self._fetch(provider.provider_id, query)
                    return parse_off(document) if provider.kind == "off" else parse_usda(document)
                return parse_custom(await provider.callback(query), provider.provider_id)

            foods = await asyncio.wait_for(invoke(), timeout_ms / 1000)
            return foods, ProviderStatus(provider.provider_id, "success")
        except asyncio.CancelledError:
            raise
        except asyncio.TimeoutError:
            return [], ProviderStatus(provider.provider_id, "error", {"code": "timeout", "message": "provider exceeded request deadline"})
        except ProviderFailure as error:
            return [], ProviderStatus(provider.provider_id, "error", {"code": error.code, "message": str(error)})
        except aiohttp.ClientError as error:
            return [], ProviderStatus(provider.provider_id, "error", {"code": "http", "message": type(error).__name__})
        except Exception as error:
            return [], ProviderStatus(provider.provider_id, "error", {"code": "provider", "message": str(error)})

    async def search(self, query, provider_ids=None, use_cache=True, timeout_ms=None):
        selected = tuple(sorted(provider_ids if provider_ids is not None else self.providers))
        snapshot = [(provider_id, self.providers[provider_id]) for provider_id in selected if provider_id in self.providers]
        cache_key = (query.strip().casefold(), tuple(provider_id for provider_id, _ in snapshot))
        now = time.monotonic()
        entry = self._cache.get(cache_key)
        if use_cache and entry and entry[0] > now:
            self._cache.move_to_end(cache_key)
            result = copy.deepcopy(entry[1])
            result.cache_hit = True
            return result
        deadline = timeout_ms if timeout_ms is not None else self.timeout_ms
        tasks = [asyncio.create_task(self._run_provider(provider, query, deadline)) for _, provider in snapshot]
        try:
            outcomes = await asyncio.gather(*tasks)
        except asyncio.CancelledError:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            raise
        foods = [food for provider_foods, _ in outcomes for food in provider_foods]
        statuses = [status for _, status in outcomes]
        statuses.sort(key=lambda item: item.provider_id)
        result = SearchResult(aggregate(foods), statuses)
        if use_cache and self.cache_capacity > 0 and self.cache_ttl_ms > 0 and all(item.status == "success" for item in statuses):
            self._cache[cache_key] = (now + self.cache_ttl_ms / 1000, copy.deepcopy(result))
            self._cache.move_to_end(cache_key)
            while len(self._cache) > self.cache_capacity:
                self._cache.popitem(last=False)
        return result
