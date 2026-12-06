using System.Text.Json;
using OpenFood;

static void Check(bool condition, string message)
{
    if (!condition) throw new InvalidOperationException(message);
}

static string Code(NativeFailure error)
{
    using var json = JsonDocument.Parse(error.Payload);
    return json.RootElement.GetProperty("code").GetString()!;
}

static byte[] ProviderReply(string id, string? cursor = null) => JsonSerializer.SerializeToUtf8Bytes(new
{
    version = 1,
    outcome = new
    {
        status = "success",
        reply = new
        {
            operation = "search",
            foods = new[] { new { identity = new { provider_id = "pantry", external_id = id }, name = "fixture",
                provenance = new { retrieved_at = "2026-01-01T00:00:00.123456789Z" } } },
            total_count = ulong.MaxValue,
            next_cursor = cursor,
        },
    },
});

const string capabilities = """
    {"text_search":true,"barcode_lookup":false,"id_lookup":false,"batch_lookup":false,"pagination":true,
     "upstream_field_selection":false,"filters":{"brand":false,"category":false,"country":false},
     "localization":{"language":false,"country":false},"restrictions":{"allow_caching":false,"allow_raw_data":false,
     "allow_extensions":false}}
    """;
byte[] register = System.Text.Encoding.UTF8.GetBytes($$$"""
    {"operation":"register_host","id":"pantry","capabilities":{{{capabilities}}},"policy":{"priority":-17}}
    """);

using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(20));
using var client = NativeBridge.Create("""{"log_level":"none"}"""u8, (packet, cancellation) =>
{
    using var json = JsonDocument.Parse(packet);
    Check(json.RootElement.GetProperty("candidates")[0].GetProperty("priority").GetInt32() == -17, "Ranker priority");
    cancellation.ThrowIfCancellationRequested();
    return Task.FromResult("""{"status":"success","scores":[-9223372036854775808]}"""u8.ToArray());
});

var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
NativeBridge.Command(client, register, async (packet, cancellation) =>
{
    using var json = JsonDocument.Parse(packet);
    var call = json.RootElement.GetProperty("call");
    string? name = call.GetProperty("query").GetString();
    if (name == "hold")
    {
        entered.SetResult();
        try { await Task.Delay(Timeout.Infinite, cancellation); }
        finally { stopped.SetResult(); }
    }
    if (name == "fail") throw new InvalidOperationException("private upstream error text");
    return call.GetProperty("cursor").ValueKind == JsonValueKind.Null ? ProviderReply("first", "second") : ProviderReply("second");
});

var first = await NativeBridge.Start(client,
    """{"operation":"search","query":"oats","options":{"ranking":"custom","deduplicate":false}}"""u8, deadline.Token);
using (var page = first.Page ?? throw new InvalidOperationException("Missing first continuation"))
using (var result = JsonDocument.Parse(first.Bytes))
{
    Check(result.RootElement.GetProperty("total_count").GetUInt64() == ulong.MaxValue, "Exact source count");
    var food = result.RootElement.GetProperty("items")[0].GetProperty("primary");
    Check(food.GetProperty("provenance").GetProperty("retrieved_at").GetString() == "2026-01-01T00:00:00.123456789Z",
        "Exact provenance timestamp");
    var next = await NativeBridge.Next(page, deadline.Token);
    Check(next.Page is null, "There should be no third page");
    using var second = JsonDocument.Parse(next.Bytes);
    Check(second.RootElement.GetProperty("items")[0].GetProperty("primary").GetProperty("identity")
        .GetProperty("external_id").GetString() == "second", "Opaque cursor round trip");
}

var failure = await NativeBridge.Start(client, """{"operation":"search","query":"fail"}"""u8, deadline.Token);
using (var payload = JsonDocument.Parse(failure.Bytes))
{
    var error = payload.RootElement.GetProperty("provider_results")[0].GetProperty("outcome").GetProperty("error");
    Check(error.GetProperty("code").GetString() == "parse" && !error.ToString().Contains("private"), "Sanitized callback error");
}

using (var cancel = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token))
{
    var pending = NativeBridge.Start(client, """{"operation":"search","query":"hold"}"""u8, cancel.Token);
    await entered.Task.WaitAsync(deadline.Token);
    NativeBridge.Command(client, """{"operation":"remove","id":"pantry"}"""u8);
    cancel.Cancel();
    try
    {
        await pending;
        throw new InvalidOperationException("Cancellation unexpectedly completed");
    }
    catch (NativeFailure error) { Check(Code(error) == "cancelled", "Native cancellation code"); }
    await stopped.Task.WaitAsync(deadline.Token);
}

using (var unit = JsonDocument.Parse(NativeBridge.Command(client,
    """{"operation":"convert","amount":2,"source":"kg","target":"g"}"""u8)))
    Check(unit.RootElement.GetDouble() == 2000, "Rust unit conversion");

const int count = 64;
int calls = 0;
var allEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
NativeBridge.Command(client, register, async (_, token) =>
{
    if (Interlocked.Increment(ref calls) == count) allEntered.SetResult();
    await release.Task.WaitAsync(token);
    return ProviderReply("retained");
});
var concurrent = Enumerable.Range(0, count).Select(i => NativeBridge.Start(client,
    JsonSerializer.SerializeToUtf8Bytes(new { operation = "search", query = $"concurrent-{i}" }), deadline.Token)).ToArray();
await allEntered.Task.WaitAsync(deadline.Token);
NativeBridge.Command(client, """{"operation":"remove","id":"pantry"}"""u8);
client.Dispose();
release.SetResult();
foreach (var outcome in await Task.WhenAll(concurrent))
    Check(outcome.Page is null && System.Text.Encoding.UTF8.GetString(outcome.Bytes).Contains("retained"),
        "Pending provider must survive removal and client handle disposal");

using var secondClient = NativeBridge.Create([]);
await NativeBridge.Start(secondClient, """{"operation":"shutdown"}"""u8, deadline.Token);
try
{
    await NativeBridge.Start(secondClient, """{"operation":"search","query":"closed"}"""u8, deadline.Token);
    throw new InvalidOperationException("Closed client admitted an operation");
}
catch (NativeFailure error) { Check(Code(error) == "client_closed", "Typed closed state"); }
Console.WriteLine("PASS OpenFood C# C ABI, P/Invoke and callback lifecycle");
