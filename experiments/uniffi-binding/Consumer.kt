package poc

import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeoutException
import java.util.function.Function
import kotlinx.coroutines.*
import kotlinx.coroutines.future.await
import kotlinx.coroutines.future.future
import uniffi.openfood_poc_uniffi.*

object JavaFacade {
    @JvmStatic
    fun search(client: Client, id: String, query: String): String =
        runBlocking { client.search(id, query) }

    @JvmStatic
    fun registerFuture(
        client: Client,
        id: String,
        callback: Function<String, CompletableFuture<String>>
    ): Boolean = client.register(id, object : Provider {
        override suspend fun search(query: String): String = try {
            callback.apply(query).await()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            throw SearchException.ProviderFailed(error.message ?: "Java provider failed")
        }
    })

    @JvmStatic
    fun searchAsync(client: Client, id: String, query: String, timeoutMillis: Long):
        CompletableFuture<String> = CoroutineScope(Dispatchers.Default).future {
        try {
            withTimeout(timeoutMillis) { client.search(id, query) }
        } catch (_: TimeoutCancellationException) {
            throw TimeoutException("Java provider exceeded its deadline")
        }
    }

}

fun main() = runBlocking {
    withTimeout(10_000) {
        Client().use { first ->
            Client().use { second ->
                val entered = CompletableDeferred<Unit>()
                val release = CompletableDeferred<Unit>()
                val callback = object : Provider {
                    override suspend fun search(query: String): String {
                        entered.complete(Unit)
                        release.await()
                        return "old:$query"
                    }
                }
                val replacement = object : Provider {
                    override suspend fun search(query: String): String {
                        yield()
                        return "new:$query"
                    }
                }
                check(first.register("test", callback))
                check(!first.register("test", replacement))
                check(second.register("test", replacement))
                val pending = async { first.search("test", "süt") }
                entered.await()
                check(first.remove("test"))
                check(runCatching { first.search("test", "") }.exceptionOrNull() is SearchException.UnknownProvider)
                check(second.search("test", "") == "new:")
                check(first.register("test", replacement))
                check((0..19).map { async { first.search("test", it.toString()) } }.awaitAll() ==
                    (0..19).map { "new:$it" })
                release.complete(Unit)
                check(pending.await() == "old:süt")
                check(first.register("broken", object : Provider {
                    override suspend fun search(query: String): String =
                        throw SearchException.ProviderFailed("provider failure")
                }))
                check(runCatching { first.search("broken", "") }.exceptionOrNull() is SearchException.ProviderFailed)
                val stopped = CompletableDeferred<Unit>()
                check(first.register("slow", object : Provider {
                    override suspend fun search(query: String): String {
                        try {
                            awaitCancellation()
                        } finally {
                            stopped.complete(Unit)
                        }
                    }
                }))
                check(runCatching {
                    withTimeout(200) { first.search("slow", "") }
                }.exceptionOrNull() is TimeoutCancellationException)
                stopped.await()

            }
        }
    }
    println("PASS Kotlin UniFFI async callbacks, typed errors, isolation, replacement and timeout cancellation")
}
