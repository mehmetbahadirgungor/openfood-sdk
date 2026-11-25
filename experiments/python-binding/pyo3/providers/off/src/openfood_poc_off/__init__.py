async def search(query: str) -> str:
    return f"off:{query}"


def register(client) -> bool:
    return client.register("off", search)
