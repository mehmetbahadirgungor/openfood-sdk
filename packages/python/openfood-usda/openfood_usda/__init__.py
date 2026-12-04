"""USDA FoodData Central provider for the OpenFood SDK."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import final

from openfood import NativeProvider

__all__ = ["UsdaProvider"]


@final
class UsdaProvider(NativeProvider):
    """Use FoodData Central with an API key supplied by the application."""

    __slots__ = ()

    def __init__(self, *, api_key: str) -> None:
        super().__init__(
            "usda",
            _library_path(),
            json.dumps({"access": "api_key", "api_key": api_key}),
        )

    @classmethod
    def with_proxy(cls, *, base_url: str) -> UsdaProvider:
        """Use a trusted HTTPS proxy that supplies its own USDA credentials."""
        provider = cls.__new__(cls)
        NativeProvider.__init__(
            provider,
            "usda",
            _library_path(),
            json.dumps({"access": "proxy", "base_url": base_url}),
        )
        return provider


def _library_path() -> Path:
    filename = {
        "linux": "libopenfood_usda_native.so",
        "darwin": "libopenfood_usda_native.dylib",
        "win32": "openfood_usda_native.dll",
    }.get(sys.platform)
    if filename is None:
        raise OSError("This platform has no FoodData Central provider wheel.")
    return Path(__file__).resolve().parent / "_native" / filename
