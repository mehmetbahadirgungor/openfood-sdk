package org.openfood.sdk

import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import org.openfood.sdk.internal.bridge.BridgeClient
import org.openfood.sdk.internal.bridge.BridgeException
import org.openfood.sdk.internal.bridge.BridgePage
import org.openfood.sdk.internal.bridge.calculateNutrition
import org.openfood.sdk.internal.bridge.convertUnit
import org.openfood.sdk.internal.bridge.normalizeFoodJson

enum class ClientLifecycle { CREATED, ACTIVE, CLOSING, CLOSED }

/** The Kotlin coroutine API. A client owns its provider registrations until removed or closed. */
class OpenFoodClient @JvmOverloads constructor(configuration: ClientConfiguration? = null, ranker: Ranker? = null) {
    private val native = bridgeCall { BridgeClient(configuration?.let(::encodeWire), ranker?.let(::RankerCallback)) }
    private val destroyed = AtomicBoolean()
    private val closeLock = Any()
    private var closeSignal: CompletableDeferred<Unit>? = null

    @JvmOverloads
    constructor(
        configuration: ClientConfiguration? = null,
        providers: List<FoodProvider>,
        ranker: Ranker? = null,
    ) : this(configuration, ranker) {
        val registered = mutableListOf<String>()
        try {
            for (provider in providers) {
                register(provider)
                registered.add(provider.id)
            }
        } catch (error: Throwable) {
            for (id in registered.asReversed()) {
                runCatching { removeProvider(id) }
            }
            destroyImmediately()
            throw error
        }
    }

    internal fun destroyImmediately() {
        if (destroyed.compareAndSet(false, true)) {
            runCatching { native.destroy() }
        }
    }

    val lifecycle: ClientLifecycle
        get() = if (destroyed.get()) {
            ClientLifecycle.CLOSED
        } else {
            try {
                ClientLifecycle.valueOf(native.lifecycle().uppercase())
            } catch (error: IllegalStateException) {
                if (destroyed.get()) ClientLifecycle.CLOSED else throw error
            }
        }

    /** Cancels outstanding work and releases the provider registry and native handle. */
    suspend fun close() {
        val (signal, owner) = synchronized(closeLock) {
            closeSignal?.let { it to false } ?: (CompletableDeferred<Unit>().also { closeSignal = it } to true)
        }
        if (!owner) {
            signal.await()
            return
        }
        withContext(NonCancellable) {
            try {
                native.shutdown()
            } finally {
                try {
                    if (destroyed.compareAndSet(false, true)) native.destroy()
                } finally {
                    signal.complete(Unit)
                }
            }
        }
    }

    @JvmOverloads
    fun register(provider: FoodProvider, policy: ProviderPolicy? = null) = activeBridgeCall {
        native.registerHost(provider.id, encodeCapabilities(provider.capabilities), ProviderCallback(provider), encodeHostPolicy(policy, provider.limits))
    }

    /** Loads an independently installed, trusted provider library with its versioned native ABI. */
    @JvmOverloads
    fun registerNativeProvider(id: String, library: File, configuration: String, policy: ProviderPolicy? = null) = activeBridgeCall {
        native.registerNative(id, library.absolutePath, configuration, policy?.let(::encodeWire))
    }

    @JvmOverloads
    fun registerNativeProvider(id: String, library: PackagedProviderLibrary, configuration: String, policy: ProviderPolicy? = null) =
        activeBridgeCall { native.registerNative(id, library.path, configuration, policy?.let(::encodeWire)) }

    fun removeProvider(id: String) = activeBridgeCall { native.removeProvider(id) }
    fun disableProvider(id: String) = activeBridgeCall { native.disableProvider(id) }
    fun enableProvider(id: String) = activeBridgeCall { native.enableProvider(id) }
    fun setProviderPriority(id: String, priority: Int) = activeBridgeCall { native.setProviderPriority(id, priority) }
    fun clearCache() = activeBridgeCall { native.clearCache() }

    fun providers(): List<ProviderInfo> = if (destroyed.get()) {
        emptyList()
    } else {
        try {
            bridgeCall { decodeWire(native.providersJson()) }
        } catch (error: IllegalStateException) {
            if (destroyed.get()) emptyList() else throw error
        }
    }

    fun provider(id: String): ProviderInfo? = if (destroyed.get()) {
        null
    } else {
        try {
            bridgeCall { native.getProviderJson(id)?.let(::decodeWire) }
        } catch (error: IllegalStateException) {
            if (destroyed.get()) null else throw error
        }
    }

    suspend fun search(query: String, options: QueryOptions? = null): SearchPage = activeBridgeCall {
        SearchPage.fromNative(native.search(query, options?.let(::encodeWire), null))
    }

    suspend fun getByBarcode(gtin: String, options: QueryOptions? = null): LookupResult = activeBridgeCall {
        decodeWire(native.getByBarcode(gtin, options?.let(::encodeWire), null))
    }

    suspend fun getById(providerId: String, externalId: String, options: QueryOptions? = null): LookupResult = activeBridgeCall {
        decodeWire(native.getById(providerId, externalId, options?.let(::encodeWire), null))
    }

    suspend fun getBatch(providerId: String, externalIds: List<String>, options: QueryOptions? = null): BatchResult = activeBridgeCall {
        decodeWire(native.getBatch(providerId, externalIds, options?.let(::encodeWire), null))
    }

    private inline fun <T> activeBridgeCall(operation: () -> T): T {
        if (destroyed.get()) throw SDKException(ErrorCode.CLIENT_CLOSED)
        return try {
            bridgeCall(operation)
        } catch (error: IllegalStateException) {
            if (destroyed.get()) throw SDKException(ErrorCode.CLIENT_CLOSED)
            throw error
        }
    }
}

/** A search result and its continuation on the originating client. */
class SearchPage private constructor(val result: SearchResult, private val native: BridgePage?) : AutoCloseable {
    private val closed = AtomicBoolean()

    suspend fun nextPage(): SearchPage? {
        if (closed.get()) throw SDKException(ErrorCode.CLIENT_CLOSED)
        return try {
            bridgeCall { native?.nextPage(null)?.let(::fromNative) }
        } catch (error: IllegalStateException) {
            if (!closed.get()) throw error
            throw SDKException(ErrorCode.CLIENT_CLOSED)
        }
    }

    override fun close() {
        if (closed.compareAndSet(false, true)) native?.destroy()
    }

    companion object {
        internal fun fromNative(page: BridgePage): SearchPage {
            var retain = false
            try {
                val result = decodeWire<SearchResult>(page.resultJson())
                retain = result.hasNextPage
                return SearchPage(result, page.takeIf { retain })
            } finally {
                if (!retain) page.destroy()
            }
        }
    }
}

object FoodUtilities {
    @JvmStatic fun normalize(food: Food): Food = bridgeCall { decodeWire(normalizeFoodJson(encodeWire(food))) }

    @JvmStatic fun convert(value: Double, source: MeasurementUnit, target: MeasurementUnit): Double = bridgeCall {
        convertUnit(value, source.code, target.code)
    }

    @JvmStatic fun calculateNutrition(nutrition: Nutrition, amount: Double, unit: MeasurementUnit): NutritionSet = bridgeCall {
        decodeWire(calculateNutrition(encodeWire(nutrition), amount, unit.code))
    }
}

internal inline fun <T> bridgeCall(operation: () -> T): T = try {
    operation()
} catch (error: BridgeException.Failure) {
    throw SDKException(decodeWire<SDKError>(error.payload))
}

private inline fun <reified T> decodeWire(packet: String): T = try {
    wireJson.decodeFromString<T>(packet)
} catch (_: IllegalArgumentException) {
    throw SDKException(ErrorCode.PARSE)
}

private inline fun <reified T> encodeWire(value: T): String = try {
    wireJson.encodeToString(value)
} catch (_: IllegalArgumentException) {
    throw SDKException(ErrorCode.INVALID_REQUEST)
}
