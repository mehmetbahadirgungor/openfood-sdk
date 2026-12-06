package org.openfood.sdk

import java.math.BigInteger
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encodeToString
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonUnquotedLiteral

internal val wireJson = Json {
    ignoreUnknownKeys = true
    classDiscriminator = "status"
}

/** JSON codecs matching the shared Rust wire format. */
object OpenFoodJson {
    @JvmStatic fun encodeFood(food: Food): String = encodePublic(food)
    @JvmStatic fun decodeFood(json: String): Food = decodePublic(json)
    @JvmStatic fun encodeNutrition(nutrition: Nutrition): String = encodePublic(nutrition)
    @JvmStatic fun decodeNutrition(json: String): Nutrition = decodePublic(json)
    @JvmStatic fun encodeQueryOptions(options: QueryOptions): String = encodePublic(options)
    @JvmStatic fun decodeQueryOptions(json: String): QueryOptions = decodePublic(json)

    private inline fun <reified T> decodePublic(json: String): T = try {
        wireJson.decodeFromString<T>(json)
    } catch (_: IllegalArgumentException) {
        throw SDKException(ErrorCode.PARSE)
    }

    private inline fun <reified T> encodePublic(value: T): String = try {
        wireJson.encodeToString(value)
    } catch (_: IllegalArgumentException) {
        throw SDKException(ErrorCode.INVALID_REQUEST)
    }
}

internal object UnsignedCountSerializer : KSerializer<BigInteger> {
    override val descriptor = PrimitiveSerialDescriptor("OpenFoodUnsignedCount", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): BigInteger {
        val token = (decoder as JsonDecoder).decodeJsonElement() as? JsonPrimitive
        val value = token?.takeUnless { it.isString }?.content?.toBigIntegerOrNull()
        if (value == null || value.signum() < 0 || value.bitLength() > 64) {
            throw SerializationException("Invalid OpenFood unsigned counter")
        }
        return value
    }

    @OptIn(ExperimentalSerializationApi::class)
    override fun serialize(encoder: Encoder, value: BigInteger) {
        if (value.signum() < 0 || value.bitLength() > 64) {
            throw SerializationException("Invalid OpenFood unsigned counter")
        }
        (encoder as JsonEncoder).encodeJsonElement(JsonUnquotedLiteral(value.toString()))
    }
}
