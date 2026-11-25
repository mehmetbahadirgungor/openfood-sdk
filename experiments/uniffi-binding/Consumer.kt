package poc

import java.lang.ref.WeakReference
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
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

private fun registerTracked(client: Client): WeakReference<Provider> {
    val callback = object : Provider {
        override suspend fun search(query: String): String = query
    }
    check(client.register("tracked-kotlin", callback))
    return WeakReference(callback)
}

private suspend fun verifyThreadedCalls(client: Client) {
    val barrier = CyclicBarrier(4)
    Executors.newFixedThreadPool(4).asCoroutineDispatcher().use { dispatcher ->
        coroutineScope {
            val calls = (0..3).map { index ->
                async(dispatcher) {
                    val thread = Thread.currentThread().id
                    barrier.await(5, TimeUnit.SECONDS)
                    check(client.search("test", index.toString()) == "new:$index")
                    thread
                }
            }
            check(calls.awaitAll().toSet().size == 4)
        }
    }
}

fun main() = runBlocking {
    withTimeout(10_000) {
        Client().use { first ->
            Client().use { second ->
                val handlesBeforeRegistration = CallbackHandles.count()
                val tracked = registerTracked(first)
                check(CallbackHandles.count() == handlesBeforeRegistration + 1)
                check(tracked.get() != null)
                check(first.remove("tracked-kotlin"))
                check(CallbackHandles.count() == handlesBeforeRegistration)
                println("PASS Kotlin UniFFI callback handle released")
                // ART does not guarantee collection during this explicit-GC probe.
                if (System.getProperty("java.vm.name") != "Dalvik") {
                    for (attempt in 0..49) {
                        if (tracked.get() == null) break
                        System.gc()
                        delay(20)
                    }
                    check(tracked.get() == null)
                    println("PASS Kotlin UniFFI callback collection")
                }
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
                verifyThreadedCalls(first)
            }
        }
    }
    println("PASS Kotlin UniFFI shared client on four OS threads")
    println("PASS Kotlin UniFFI async callbacks, typed errors, isolation, replacement and timeout cancellation")
}
