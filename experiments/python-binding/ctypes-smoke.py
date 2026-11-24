"""C ABI baseline for the independent Rust provider libraries.

This does not claim to validate PyO3. It checks what a packaged Python wrapper
would load through ctypes while Rust itself is absent from the runtime PATH.
"""

import asyncio
import ctypes
import sys
from pathlib import Path


def load_provider(path: str, expected_prefix: str):
    library = ctypes.CDLL(str(Path(path).resolve()))
    abi_version = library.poc_abi_version
    abi_version.argtypes = []
    abi_version.restype = ctypes.c_uint32
    if abi_version() != 1:
        raise AssertionError(f"{path}: incompatible ABI")

    native_search = library.poc_search
    native_search.argtypes = [
        ctypes.POINTER(ctypes.c_uint8),
        ctypes.c_size_t,
        ctypes.POINTER(ctypes.c_uint8),
        ctypes.c_size_t,
    ]
    native_search.restype = ctypes.c_ssize_t

    def search(query: str) -> str:
        encoded = query.encode("utf-8")
        input_storage = ctypes.create_string_buffer(max(1, len(encoded)))
        if encoded:
            ctypes.memmove(input_storage, encoded, len(encoded))
        output_capacity = len(encoded) + 32
        output_storage = (ctypes.c_uint8 * output_capacity)()
        count = native_search(
            ctypes.cast(input_storage, ctypes.POINTER(ctypes.c_uint8)),
            len(encoded),
            output_storage,
            output_capacity,
        )
        if count < 0 or count > output_capacity:
            raise RuntimeError(f"native provider returned status {count}")
        value = bytes(output_storage[:count]).decode("utf-8")
        if not value.startswith(expected_prefix):
            raise AssertionError(f"{path}: unexpected provider prefix {value!r}")
        return value

    return search, native_search


async def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("usage: ctypes-smoke.py OFF_LIBRARY USDA_LIBRARY")

    off, off_native = load_provider(sys.argv[1], "off:")
    usda, usda_native = load_provider(sys.argv[2], "usda:")
    for query in ("apple", "süt", ""):
        if off(query) != f"off:{query}" or usda(query) != f"usda:{query}":
            raise AssertionError(f"provider ABI mismatch for {query!r}")

    oversized = "x" * 4097
    encoded = oversized.encode("utf-8")
    input_storage = ctypes.create_string_buffer(encoded)
    output_storage = (ctypes.c_uint8 * (len(encoded) + 32))()
    status = off_native(
        ctypes.cast(input_storage, ctypes.POINTER(ctypes.c_uint8)),
        len(encoded),
        output_storage,
        len(output_storage),
    )
    if status != -1:
        raise AssertionError(f"expected native input rejection, got {status}")

    async def wrapped(search, query: str) -> str:
        await asyncio.sleep(0)
        return search(query)

    custom_provider = async_def_custom_provider()
    results = await asyncio.gather(
        wrapped(off, "concurrent"),
        wrapped(usda, "concurrent"),
        custom_provider("concurrent"),
    )
    if results != ["off:concurrent", "usda:concurrent", "custom:concurrent"]:
        raise AssertionError(f"unexpected async results: {results}")
    print("PASS Python ctypes ABI baseline: independent packages, UTF-8, async wrapper, errors")


def async_def_custom_provider():
    async def provider(query: str) -> str:
        await asyncio.sleep(0.001)
        return f"custom:{query}"

    return provider


if __name__ == "__main__":
    asyncio.run(main())
