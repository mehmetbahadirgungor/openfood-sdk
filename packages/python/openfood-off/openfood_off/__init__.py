"""Open Food Facts provider for the OpenFood SDK."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import final

from openfood import NativeProvider

__all__ = ["OpenFoodFactsProvider"]


@final
class OpenFoodFactsProvider(NativeProvider):
    """Use Open Food Facts with an identifying HTTP User-Agent."""

    __slots__ = ()

    def __init__(
        self,
        *,
        user_agent: str,
        product_base: str | None = None,
        search_base: str | None = None,
    ) -> None:
        configuration: dict[str, str | dict[str, str]] = {"user_agent": user_agent}
        if product_base is not None and search_base is not None:
            configuration["endpoints"] = {
                "product_base": product_base,
                "search_base": search_base,
            }
        elif product_base is not None or search_base is not None:
            raise ValueError("Provide product_base and search_base together.")
        super().__init__("off", _library_path(), json.dumps(configuration))


def _library_path() -> Path:
    filename = {
        "linux": "libopenfood_off_native.so",
        "darwin": "libopenfood_off_native.dylib",
        "win32": "openfood_off_native.dll",
    }.get(sys.platform)
    if filename is None:
        raise OSError("This platform has no Open Food Facts provider wheel.")
    return Path(__file__).resolve().parent / "_native" / filename
