# OpenFood SDK for Python

The Python core package exposes an asyncio client backed by the shared Rust SDK.
It provides typed food and nutrition records, search and lookup, per-client
provider management, and cooperative cancellation.

Use `async with OpenFoodClient(providers=[...]) as client` to close a client
automatically. Implement `FoodProvider` to use an application-owned data source.
Provider methods receive a read-only cancellation signal for that attempt.

The repository's Python checks install the compiled wheel into a fresh virtual
environment. See the [implementation ledger](../../../IMPLEMENTATION_STATUS.md)
for the verified interpreter and package matrix.
