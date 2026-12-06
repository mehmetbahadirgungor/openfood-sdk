package org.openfood.sdk

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonElement

@Serializable
data class FoodIdentity @JvmOverloads constructor(
    @SerialName("provider_id") val providerId: String,
    @SerialName("external_id") val externalId: String,
    val gtin: String? = null,
)

@Serializable
data class Provenance @JvmOverloads constructor(
    /** The source's ISO 8601 UTC timestamp, including fractional second precision. */
    @SerialName("retrieved_at") val retrievedAt: String,
    @SerialName("source_url") val sourceUrl: String? = null,
    val license: String? = null,
    @SerialName("updated_at") val updatedAt: String? = null,
)

@Serializable(with = FoodTypeSerializer::class)
enum class FoodType {
    GENERIC, BRANDED, PREPARED, RESTAURANT, SUPPLEMENT, OTHER, UNKNOWN,
}

internal object FoodTypeSerializer : KSerializer<FoodType> {
    override val descriptor = PrimitiveSerialDescriptor("OpenFoodFoodType", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): FoodType {
        val code = decoder.decodeString()
        return FoodType.entries.firstOrNull { it.name.lowercase() == code } ?: FoodType.UNKNOWN
    }

    override fun serialize(encoder: Encoder, value: FoodType) = encoder.encodeString(value.name.lowercase())
}

@Serializable
data class Serving @JvmOverloads constructor(
    val id: String,
    val amount: Double,
    val unit: MeasurementUnit,
    @SerialName("weight_g") val weightG: Double? = null,
    @SerialName("volume_ml") val volumeMl: Double? = null,
    val description: String? = null,
)

@Serializable
data class Ingredients @JvmOverloads constructor(val text: String? = null, val items: List<String>? = null)

@Serializable
data class Allergens @JvmOverloads constructor(val contains: List<String>? = null, val traces: List<String>? = null)

@Serializable
data class FoodImage @JvmOverloads constructor(
    val url: String,
    val role: String? = null,
    val language: String? = null,
    val license: String? = null,
)

@Serializable
data class Packaging @JvmOverloads constructor(
    val shape: String? = null,
    val material: String? = null,
    val quantity: String? = null,
)

@Serializable
data class LocalizedFood @JvmOverloads constructor(
    val name: String? = null,
    val description: String? = null,
    @SerialName("ingredients_text") val ingredientsText: String? = null,
)

@Serializable
data class Localization @JvmOverloads constructor(
    val language: String? = null,
    val variants: Map<String, LocalizedFood>? = null,
)

@Serializable
data class Food @JvmOverloads constructor(
    val identity: FoodIdentity,
    val name: String,
    val provenance: Provenance,
    val brands: List<String>? = null,
    val description: String? = null,
    val manufacturer: String? = null,
    @SerialName("food_type") val foodType: FoodType? = null,
    val categories: List<String>? = null,
    val tags: List<String>? = null,
    val nutrition: Nutrition? = null,
    val servings: List<Serving>? = null,
    val ingredients: Ingredients? = null,
    val allergens: Allergens? = null,
    val additives: List<String>? = null,
    val media: List<FoodImage>? = null,
    val packaging: List<Packaging>? = null,
    val localization: Localization? = null,
    val extensions: Map<String, Map<String, JsonElement>>? = null,
    @SerialName("raw_data") val rawData: String? = null,
) {
    val gtin: String? get() = identity.gtin

    override fun toString(): String = "Food(${identity.providerId}, ${identity.externalId}, $name)"
}
