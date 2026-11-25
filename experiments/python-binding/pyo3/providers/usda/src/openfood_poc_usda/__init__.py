async def search(query: str) -> str:
    return f"usda:{query}"


def register(client) -> bool:
    return client.register("usda", search)
