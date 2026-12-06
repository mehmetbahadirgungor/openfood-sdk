import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.openfood.sdk.internal.bridge.BridgeClient
import org.openfood.sdk.internal.bridge.BridgeException
import org.openfood.sdk.internal.bridge.Cancellation
import org.openfood.sdk.internal.bridge.HostCallback
import org.openfood.sdk.internal.bridge.convertUnit

private const val capabilities = """{"text_search":true,"barcode_lookup":false,"id_lookup":false,
    "batch_lookup":false,"pagination":true,"upstream_field_selection":false,
    "filters":{"brand":false,"category":false,"country":false},"localization":{"language":false,"country":false},
    "restrictions":{"allow_caching":false,"allow_raw_data":false,"allow_extensions":false}}"""

private class Pantry : HostCallback {
    val entered = CompletableDeferred<Unit>()
    val stopped = CompletableDeferred<Unit>()

    override suspend fun call(packet: String, cancellation: Cancellation): String = cancellation.use {
        check(packet.contains("\"operation\":\"search\""))
        if (packet.contains("\"query\":\"hold\"")) {
            entered.complete(Unit)
            try {
                cancellation.whenCancelled()
                throw BridgeException.Failure("""{"code":"cancelled"}""")
            } finally {
                stopped.complete(Unit)
            }
        }
        if (packet.contains("\"query\":\"fail\"")) {
            throw BridgeException.Failure("""{"code":"rate_limit","details":{"retry_after_millis":18446744073709551615}}""")
        }
        val second = packet.contains("\"cursor\":\"second\"")
        val externalId = if (second) "two" else "one"
        val nextCursor = if (second) "null" else "\"second\""
        """{"version":1,"outcome":{"status":"success","reply":{"operation":"search","foods":[
            {"identity":{"provider_id":"pantry","external_id":"$externalId"},"name":"fixture",
             "provenance":{"retrieved_at":"2026-01-01T00:00:00.123456789Z"}}],
            "total_count":18446744073709551615,"next_cursor":$nextCursor}}}"""
    }
}

private class Ranker : HostCallback {
    override suspend fun call(packet: String, cancellation: Cancellation): String = cancellation.use {
        check(packet.contains("\"query\":\"oats\"") && packet.contains("\"priority\":-17"))
        """{"status":"success","scores":[-9223372036854775808]}"""
    }
}

private suspend fun verifyCancellation(client: BridgeClient, explicit: Boolean) = coroutineScope {
    val provider = Pantry()
    client.registerHost("pantry", capabilities, provider, null)
    Cancellation().use { token ->
        val pending = async { runCatching { client.search("hold", null, token).use { it.resultJson() } } }
        provider.entered.await()
        client.removeProvider("pantry")
        if (explicit) {
            token.cancel()
            val failure = pending.await().exceptionOrNull() as BridgeException.Failure
            check(failure.payload.contains("\"cancelled\""))
        } else {
            pending.cancelAndJoin()
        }
        provider.stopped.await()
    }
}

fun main() = runBlocking {
    withTimeout(12_000) {
        BridgeClient("""{"log_level":"none"}""", Ranker()).use { client ->
            check(client.lifecycle() == "created")
            client.registerHost("pantry", capabilities, Pantry(), """{"priority":-17}""")
            val options = """{"ranking":"custom","deduplicate":false}"""
            client.search("oats", options, null).use { page ->
                val first = page.resultJson()
                check(first.contains("\"total_count\":18446744073709551615"))
                check(first.contains("2026-01-01T00:00:00.123456789Z"))
                check(first.contains("\"external_id\":\"one\""))
                checkNotNull(page.nextPage(null)).use { next ->
                    check(next.resultJson().contains("\"external_id\":\"two\""))
                    check(next.nextPage(null) == null)
                }
            }
            client.search("fail", null, null).use {
                check(it.resultJson().contains("\"retry_after_millis\":18446744073709551615"))
            }
            check(convertUnit(2.0, "kg", "g") == 2000.0)
            client.removeProvider("pantry")
            verifyCancellation(client, explicit = true)
            verifyCancellation(client, explicit = false)
            client.shutdown()
            check(client.lifecycle() == "closed")
        }
        println("PASS OpenFood Kotlin UniFFI bridge")
    }
}
