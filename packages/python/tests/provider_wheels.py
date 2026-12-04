"""Exercise the official wheels from a clean Python consumer."""

import asyncio
from importlib.util import find_spec
import sys

from openfood import ErrorCode, NativeProvider, OpenFoodClient, SdkError


async def check_wheels(selection: str) -> None:
    providers: list[NativeProvider] = []
    endpoint = "https://127.0.0.1:9"
    if selection in {"off", "both"}:
        from openfood_off import OpenFoodFactsProvider

        providers.append(
            OpenFoodFactsProvider(
                user_agent="OpenFood fixture/0.1 (contact@example.invalid)",
                product_base=endpoint,
                search_base=endpoint,
            )
        )
    else:
        assert find_spec("openfood_off") is None

    if selection in {"usda", "both"}:
        from openfood_usda import UsdaProvider

        providers.append(UsdaProvider.with_proxy(base_url=f"{endpoint}/fdc/v1"))
        credential = "synthetic-key-for-repr-test"
        direct = UsdaProvider(api_key=credential)
        assert credential not in repr(direct)
        async with OpenFoodClient(providers=[direct]) as client:
            assert client.get_provider("usda") is not None
        try:
            OpenFoodClient(providers=[UsdaProvider(api_key=" ")])
        except SdkError as error:
            assert error.code is ErrorCode.AUTHENTICATION
        else:
            raise AssertionError("registration accepted a malformed key")
    else:
        assert find_spec("openfood_usda") is None

    async with OpenFoodClient(providers=providers) as client:
        assert {item.id for item in client.providers} == {p.id for p in providers}
        for provider in providers:
            info = client.get_provider(provider.id)
            assert info is not None and info.capabilities.id_lookup
            assert provider.library_path.is_file()
            result = await client.get_by_id("fixture.invalid", provider=provider.id)
            assert result.provider_results[0].provider_id == provider.id
            assert (
                result.provider_results[0].outcome.error.code
                is ErrorCode.INVALID_REQUEST
            )
            client.remove_provider(provider.id)
            assert client.get_provider(provider.id) is None
    print(f"Installed Python wheel fixture passed ({selection}).")


if __name__ == "__main__":
    asyncio.run(check_wheels(sys.argv[1]))
