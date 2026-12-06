package org.openfood.sdk

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.openfood.sdk.internal.bridge.BridgeException
import org.openfood.sdk.internal.bridge.Cancellation
import org.openfood.sdk.internal.bridge.HostCallback

private val capabilitiesJson = Json(wireJson) { encodeDefaults = true }

internal fun encodeCapabilities(capabilities: ProviderCapabilities): String = capabilitiesJson.encodeToString(capabilities)

internal fun encodeHostPolicy(policy: ProviderPolicy?, limits: HostProviderLimits): String = wireJson.encodeToString(
    JsonObject(
        wireJson.encodeToJsonElement(ProviderPolicy.serializer(), policy ?: ProviderPolicy()).fields() +
            wireJson.encodeToJsonElement(HostProviderLimits.serializer(), limits).fields(),
    ),
)

internal class ProviderCallback(private val provider: FoodProvider) : HostCallback {
    override suspend fun call(packet: String, cancellation: Cancellation): String = callback(cancellation) { signal ->
        val request = wireJson.decodeFromString<ProviderPacket>(packet)
        if (request.version != 1) throw SDKException(ErrorCode.PARSE)
        val context = request.options.context(signal)
        val operation = (request.call["operation"] as? JsonPrimitive)?.content
        val reply = when (operation) {
            "search" -> {
                val search = wireJson.decodeFromJsonElement(ProviderSearchRequest.serializer(), request.call)
                wireJson.encodeToJsonElement(ProviderSearchPage.serializer(), provider.search(search, context)).fields()
            }
            "barcode" -> {
                val lookup = wireJson.decodeFromJsonElement(BarcodeCall.serializer(), request.call)
                wireJson.encodeToJsonElement(ProviderBarcodeResult.serializer(), provider.getByBarcode(lookup.gtin, context)).fields()
            }
            "id" -> {
                val lookup = wireJson.decodeFromJsonElement(IdCall.serializer(), request.call)
                wireJson.encodeToJsonElement(IdReply.serializer(), IdReply(provider.getById(lookup.externalId, context))).fields()
            }
            "batch" -> {
                val batch = wireJson.decodeFromJsonElement(BatchCall.serializer(), request.call)
                wireJson.encodeToJsonElement(BatchReply.serializer(), BatchReply(provider.getBatch(batch.externalIds, context))).fields()
            }
            else -> throw SDKException(ErrorCode.PARSE)
        }
        val payload = JsonObject(reply + ("operation" to JsonPrimitive(operation)))
        wireJson.encodeToString(ProviderResponse(1, OperationSuccess("success", payload)))
    }

    @Serializable private data class BarcodeCall(val gtin: String)
    @Serializable private data class IdCall(@SerialName("external_id") val externalId: String)
    @Serializable private data class BatchCall(@SerialName("external_ids") val externalIds: List<String>)
    @Serializable private data class IdReply(val food: Food?)
    @Serializable private data class BatchReply(val items: List<BatchItem>)
}

internal class RankerCallback(private val ranker: Ranker) : HostCallback {
    override suspend fun call(packet: String, cancellation: Cancellation): String = callback(cancellation) { signal ->
        val request = wireJson.decodeFromString<RankRequest>(packet)
        val scores = ranker.score(request.candidates, request.query, signal)
        wireJson.encodeToString(RankReply("success", scores))
    }

    @Serializable private data class RankRequest(val query: String, val candidates: List<RankingCandidate>)
    @Serializable private data class RankReply(val status: String, val scores: List<Long>)
}

private suspend fun callback(token: Cancellation, operation: suspend (RequestCancellation) -> String): String = coroutineScope {
    val signal = RequestCancellation(token, this)
    try {
        signal.checkCancellation()
        operation(signal)
    } catch (error: CancellationException) {
        throw BridgeException.Failure(wireJson.encodeToString(SDKError(ErrorCode.CANCELLED)))
    } catch (error: Exception) {
        val failure = (error as? SDKException)?.error ?: SDKError(ErrorCode.PARSE)
        throw BridgeException.Failure(wireJson.encodeToString(failure))
    } finally {
        withContext(NonCancellable) {
            signal.finish()
        }
    }
}

private fun JsonElement.fields(): Map<String, JsonElement> = this as JsonObject

@Serializable
private data class ProviderPacket(val version: Int, val call: JsonObject, val options: ProviderOptions)

@Serializable
private data class ProviderOptions(
    val projection: FoodProjection,
    val language: String?,
    val country: String?,
    @SerialName("language_fallback") val languageFallback: LanguageFallback,
    @SerialName("fallback_languages") val fallbackLanguages: List<String>,
) {
    fun context(cancellation: RequestCancellation) = ProviderContext(
        projection, language, country, languageFallback, fallbackLanguages, cancellation,
    )
}

@Serializable
private data class ProviderResponse(val version: Int, val outcome: OperationSuccess)

@Serializable
private data class OperationSuccess(val status: String, val reply: JsonObject)
