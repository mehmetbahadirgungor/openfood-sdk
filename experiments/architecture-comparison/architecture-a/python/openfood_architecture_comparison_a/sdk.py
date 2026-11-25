import json

from ._native import Client as _NativeClient
from ._native import ProviderError
from ._native import normalize_gtin
from ._native import process_documents


class Client:
    def __init__(self, base_url, timeout_ms=1000, cache_ttl_ms=1000, cache_capacity=128):
        self._native = _NativeClient(base_url, timeout_ms, cache_ttl_ms, cache_capacity)

    def register(self, provider_id, callback):
        return self._native.register(provider_id, callback)

    def remove(self, provider_id):
        return self._native.remove(provider_id)

    def clear_cache(self):
        self._native.clear_cache()

    async def search(self, query, provider_ids=None, use_cache=True, timeout_ms=1000):
        encoded = await self._native.search(query, provider_ids, use_cache, timeout_ms)
        return json.loads(encoded)

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_args):
        return None
