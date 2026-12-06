package org.openfood.sdk

import java.math.BigInteger
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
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
