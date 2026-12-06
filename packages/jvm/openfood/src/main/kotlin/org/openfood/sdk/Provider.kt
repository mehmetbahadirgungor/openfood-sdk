package org.openfood.sdk

import java.math.BigInteger
import java.util.concurrent.CompletableFuture
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import org.openfood.sdk.internal.bridge.Cancellation
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class FilterCapabilities @JvmOverloads constructor(
    val brand: Boolean = false,
    val category: Boolean = false,
    val country: Boolean = false,
)

@Serializable
data class LocalizationCapabilities @JvmOverloads constructor(val language: Boolean = false, val country: Boolean = false)

@Serializable
data class ProviderRestrictions @JvmOverloads constructor(
    @SerialName("allow_caching") val allowCaching: Boolean = false,
    @SerialName("allow_raw_data") val allowRawData: Boolean = false,
    @SerialName("allow_extensions") val allowExtensions: Boolean = false,
)

@Serializable
data class ProviderCapabilities @JvmOverloads constructor(
    @SerialName("text_search") val textSearch: Boolean = false,
    @SerialName("barcode_lookup") val barcodeLookup: Boolean = false,
    @SerialName("id_lookup") val idLookup: Boolean = false,
    @SerialName("batch_lookup") val batchLookup: Boolean = false,
    val pagination: Boolean = false,
    @SerialName("upstream_field_selection") val upstreamFieldSelection: Boolean = false,
    val filters: FilterCapabilities = FilterCapabilities(),
    val localization: LocalizationCapabilities = LocalizationCapabilities(),
    @SerialName("max_page_size") val maxPageSize: Long? = null,
    @SerialName("max_batch_size") val maxBatchSize: Long? = null,
    val restrictions: ProviderRestrictions = ProviderRestrictions(),
)

@Serializable
enum class ProviderStatus {
    @SerialName("unknown") UNKNOWN,
    @SerialName("available") AVAILABLE,
    @SerialName("unavailable") UNAVAILABLE,
    @SerialName("rate_limited") RATE_LIMITED,
}

@Serializable
data class ProviderInfo(
    val id: String,
    val enabled: Boolean,
    val priority: Int,
    val capabilities: ProviderCapabilities,
    val status: ProviderStatus,
)

@Serializable
data class FoodProjection(
    val profile: DataProfile,
    val fields: Set<FoodField>?,
    val nutrients: Set<String>?,
    @SerialName("include_extensions") val includeExtensions: Boolean,
    @SerialName("include_raw_data") val includeRawData: Boolean,
)

/** A cancellation signal scoped to the provider or ranking callback. */
class RequestCancellation internal constructor(
    private val token: Cancellation,
    private val scope: CoroutineScope? = null,
) {
    private val finished = AtomicBoolean()
    private val watcherLock = Any()
    private var watcherFuture: CompletableFuture<Void?>? = null
    private var watcherJob: Job? = null

    val isCancelled: Boolean get() = finished.get() || try {
        token.isCancelled()
    } catch (error: IllegalStateException) {
        if (!finished.get()) throw error
        true
    }

    fun checkCancellation() {
        if (isCancelled) throw SDKException(ErrorCode.CANCELLED)
    }

    suspend fun awaitCancellation() {
        if (finished.get()) return
        try {
            token.whenCancelled()
        } catch (error: IllegalStateException) {
            if (!finished.get()) throw error
        }
    }

    fun whenCancelled(): CompletableFuture<Void?> {
        synchronized(watcherLock) {
            watcherFuture?.let { return it }
            val future = CompletableFuture<Void?>()
            watcherFuture = future
            val watchScope = scope
            if (isCancelled || watchScope == null) {
                future.complete(null)
                return future
            }
            watcherJob = watchScope.launch {
                try {
                    awaitCancellation()
                } finally {
                    future.complete(null)
                }
            }
            return future
        }
    }

    internal suspend fun finish() {
        finished.set(true)
        val job: Job?
        val future: CompletableFuture<Void?>?
        synchronized(watcherLock) {
            job = watcherJob
            future = watcherFuture
        }
        job?.cancelAndJoin()
        future?.complete(null)
        token.destroy()
    }
}

data class ProviderContext(
    val projection: FoodProjection,
    val language: String?,
    val country: String?,
    val languageFallback: LanguageFallback,
    val fallbackLanguages: List<String>,
    val cancellation: RequestCancellation,
)

@Serializable
data class ProviderSearchRequest(
    val query: String,
    @SerialName("page_size") val pageSize: Long,
    val cursor: String?,
    val filters: SearchFilters,
)

@Serializable
data class ProviderSearchPage @JvmOverloads constructor(
    val foods: List<Food>,
    @SerialName("total_count") @Serializable(with = UnsignedCountSerializer::class) val totalCount: BigInteger? = null,
    @SerialName("next_cursor") val nextCursor: String? = null,
    @SerialName("partial_error") val partialError: SDKError? = null,
)

@Serializable
data class ProviderBarcodeResult @JvmOverloads constructor(
    val foods: List<Food>,
    @SerialName("partial_error") val partialError: SDKError? = null,
)

/** Implement the operations declared by [capabilities]. Calls may run concurrently. */
interface FoodProvider {
    val id: String
    val capabilities: ProviderCapabilities
    val limits: HostProviderLimits get() = HostProviderLimits()

    suspend fun search(request: ProviderSearchRequest, context: ProviderContext): ProviderSearchPage = unsupportedOperation()
    suspend fun getByBarcode(gtin: String, context: ProviderContext): ProviderBarcodeResult = unsupportedOperation()
    suspend fun getById(externalId: String, context: ProviderContext): Food? = unsupportedOperation()
    suspend fun getBatch(externalIds: List<String>, context: ProviderContext): List<BatchItem> = unsupportedOperation()
}

internal fun unsupportedOperation(): Nothing = throw SDKException(ErrorCode.UNSUPPORTED_OPERATION)

@Serializable
data class RankingCandidate(val food: Food, val priority: Int)

/** Return one score per candidate in the same order. Higher scores rank first. */
fun interface Ranker {
    suspend fun score(candidates: List<RankingCandidate>, query: String, cancellation: RequestCancellation): List<Long>
}
