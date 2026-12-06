# OpenFood SDK for Node.js

The `openfood` package provides a typed asynchronous client backed by the
shared Rust SDK. The Node.js package uses a prebuilt native addon.

Register an application-owned `FoodProvider` to search a local pantry or other
data source. Declare its capabilities so the client can route requests and
preserve source restrictions. Use an `AbortSignal` to cancel a request and
call `close()` when the client is finished. The signal supplied to a provider
or ranker describes that attempt, and aborts when the attempt ends.

Custom rankers return one signed 64-bit `bigint` score per projected candidate
in request order. Select `ranking: "custom"` to enable the configured ranker.
SDK totals and source indexes are also represented as `bigint`.

Set client defaults, cache bounds and resilience in `ClientOptions.config`.
Pass provider-specific overrides as the second argument to `registerProvider`.
Durations use whole milliseconds. Node.js writes redacted diagnostics to
standard error. Select a level with `config.logLevel` or use `"none"` to disable
the diagnostic output for a client.
