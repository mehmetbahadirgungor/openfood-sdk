package org.openfood.sdk

import java.math.BigInteger
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.nullable
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** A stable measurement code, including provider-specific measurements. */
@Serializable(with = MeasurementUnitSerializer::class)
data class MeasurementUnit(val code: String) {
    init {
        require(code.isNotEmpty() && !code.first().isWhitespace() && !code.last().isWhitespace() &&
            code.none { it.isISOControl() }) { "Invalid OpenFood measurement unit" }
    }

    companion object {
        @JvmField val KILOGRAM = MeasurementUnit("kg")
        @JvmField val GRAM = MeasurementUnit("g")
        @JvmField val MILLIGRAM = MeasurementUnit("mg")
        @JvmField val MICROGRAM = MeasurementUnit("µg")
        @JvmField val LITER = MeasurementUnit("L")
        @JvmField val MILLILITER = MeasurementUnit("mL")
        @JvmField val KILOCALORIE = MeasurementUnit("kcal")
        @JvmField val KILOJOULE = MeasurementUnit("kJ")
        @JvmField val INTERNATIONAL_UNIT = MeasurementUnit("IU")
    }
}

internal object MeasurementUnitSerializer : KSerializer<MeasurementUnit> {
    override val descriptor = PrimitiveSerialDescriptor("OpenFoodMeasurementUnit", PrimitiveKind.STRING)
    override fun deserialize(decoder: Decoder) = MeasurementUnit(decoder.decodeString())
    override fun serialize(encoder: Encoder, value: MeasurementUnit) = encoder.encodeString(value.code)
}

enum class StandardNutrient(val code: String) {
    ENERGY_KCAL("energy_kcal"), ENERGY_KJ("energy_kj"),
    ENERGY_ATWATER_GENERAL("energy_atwater_general"), ENERGY_ATWATER_SPECIFIC("energy_atwater_specific"),
    PROTEIN("protein"), FAT("fat"), SATURATED_FAT("saturated_fat"), CHOLESTEROL("cholesterol"),
    CARBOHYDRATES("carbohydrates"), CARBOHYDRATE_BY_DIFFERENCE("carbohydrate_by_difference"),
    SUGARS("sugars"), FIBER("fiber"), SALT("salt"), SODIUM("sodium"), ALCOHOL("alcohol"),
    CALCIUM("calcium"), IRON("iron"), MAGNESIUM("magnesium"), PHOSPHORUS("phosphorus"),
    POTASSIUM("potassium"), VITAMIN_B12("vitamin_b12"), VITAMIN_C("vitamin_c"),
}

@Serializable(with = NutritionBasisSerializer::class)
enum class NutritionBasis {
    @SerialName("standard_amount") STANDARD_AMOUNT,
    @SerialName("serving") SERVING,
    @SerialName("custom") CUSTOM,
    @SerialName("unknown") UNKNOWN,
}

internal object NutritionBasisSerializer : KSerializer<NutritionBasis> {
    override val descriptor = PrimitiveSerialDescriptor("OpenFoodNutritionBasis", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): NutritionBasis = when (decoder.decodeString()) {
        "standard_amount" -> NutritionBasis.STANDARD_AMOUNT
        "serving" -> NutritionBasis.SERVING
        "custom" -> NutritionBasis.CUSTOM
        else -> NutritionBasis.UNKNOWN
    }

    override fun serialize(encoder: Encoder, value: NutritionBasis) = encoder.encodeString(when (value) {
        NutritionBasis.STANDARD_AMOUNT -> "standard_amount"
        NutritionBasis.SERVING -> "serving"
        NutritionBasis.CUSTOM -> "custom"
        NutritionBasis.UNKNOWN -> "unknown"
    })
}

@Serializable(with = NutrientValueKindSerializer::class)
enum class NutrientValueKind {
    @SerialName("reported") REPORTED,
    @SerialName("source_computed") SOURCE_COMPUTED,
    @SerialName("estimated") ESTIMATED,
    @SerialName("sdk_calculated") SDK_CALCULATED,
    @SerialName("unknown") UNKNOWN,
}

internal object NutrientValueKindSerializer : KSerializer<NutrientValueKind> {
    override val descriptor = PrimitiveSerialDescriptor("OpenFoodNutrientValueKind", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): NutrientValueKind = when (decoder.decodeString()) {
        "reported" -> NutrientValueKind.REPORTED
        "source_computed" -> NutrientValueKind.SOURCE_COMPUTED
        "estimated" -> NutrientValueKind.ESTIMATED
        "sdk_calculated" -> NutrientValueKind.SDK_CALCULATED
        else -> NutrientValueKind.UNKNOWN
    }

    override fun serialize(encoder: Encoder, value: NutrientValueKind) = encoder.encodeString(when (value) {
        NutrientValueKind.REPORTED -> "reported"
        NutrientValueKind.SOURCE_COMPUTED -> "source_computed"
        NutrientValueKind.ESTIMATED -> "estimated"
        NutrientValueKind.SDK_CALCULATED -> "sdk_calculated"
        NutrientValueKind.UNKNOWN -> "unknown"
    })
}

internal object NonNegativeDoubleSerializer : KSerializer<Double> {
    override val descriptor = PrimitiveSerialDescriptor("OpenFoodNonNegativeDouble", PrimitiveKind.DOUBLE)

    override fun deserialize(decoder: Decoder): Double {
        val value = decoder.decodeDouble()
        if (!value.isFinite() || value < 0.0) throw SerializationException("OpenFood value must be finite and nonnegative")
        return if (value == 0.0) 0.0 else value
    }

    override fun serialize(encoder: Encoder, value: Double) {
        if (!value.isFinite() || value < 0.0) throw SerializationException("OpenFood value must be finite and nonnegative")
        encoder.encodeDouble(if (value == 0.0) 0.0 else value)
    }
}

internal object NullableNonNegativeDoubleSerializer : KSerializer<Double?> by NonNegativeDoubleSerializer.nullable

@Serializable(with = PreparationStateSerializer::class)
sealed interface PreparationState {
    data object AsSold : PreparationState
    data object Prepared : PreparationState
    data object Unknown : PreparationState
    data class Other(val label: String) : PreparationState
}

@Serializable(with = NutrientQualifierSerializer::class)
sealed interface NutrientQualifier {
    data object LessThan : NutrientQualifier
    data object LessThanOrEqual : NutrientQualifier
    data object GreaterThan : NutrientQualifier
    data object GreaterThanOrEqual : NutrientQualifier
    data object Approximate : NutrientQualifier
    data class Other(val label: String) : NutrientQualifier
}

private fun JsonElement.label(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

private fun JsonElement.otherLabel(): String = (this as? JsonObject)?.get("other")?.label()
    ?: throw SerializationException("Invalid OpenFood source label")

private fun otherLabel(label: String) = JsonObject(mapOf("other" to JsonPrimitive(label)))

internal object PreparationStateSerializer : KSerializer<PreparationState> {
    override val descriptor = JsonElement.serializer().descriptor

    override fun deserialize(decoder: Decoder): PreparationState {
        val value = (decoder as JsonDecoder).decodeJsonElement()
        return when (value.label()) {
            "as_sold" -> PreparationState.AsSold
            "prepared" -> PreparationState.Prepared
            "unknown" -> PreparationState.Unknown
            null -> PreparationState.Other(value.otherLabel())
            else -> throw SerializationException("Invalid preparation state")
        }
    }

    override fun serialize(encoder: Encoder, value: PreparationState) {
        val element = when (value) {
            PreparationState.AsSold -> JsonPrimitive("as_sold")
            PreparationState.Prepared -> JsonPrimitive("prepared")
            PreparationState.Unknown -> JsonPrimitive("unknown")
            is PreparationState.Other -> otherLabel(value.label)
        }
        (encoder as JsonEncoder).encodeJsonElement(element)
    }
}

internal object NutrientQualifierSerializer : KSerializer<NutrientQualifier> {
    override val descriptor = JsonElement.serializer().descriptor

    override fun deserialize(decoder: Decoder): NutrientQualifier {
        val value = (decoder as JsonDecoder).decodeJsonElement()
        return when (value.label()) {
            "less_than" -> NutrientQualifier.LessThan
            "less_than_or_equal" -> NutrientQualifier.LessThanOrEqual
            "greater_than" -> NutrientQualifier.GreaterThan
            "greater_than_or_equal" -> NutrientQualifier.GreaterThanOrEqual
            "approximate" -> NutrientQualifier.Approximate
            null -> NutrientQualifier.Other(value.otherLabel())
            else -> throw SerializationException("Invalid nutrient qualifier")
        }
    }

    override fun serialize(encoder: Encoder, value: NutrientQualifier) {
        val element = when (value) {
            NutrientQualifier.LessThan -> JsonPrimitive("less_than")
            NutrientQualifier.LessThanOrEqual -> JsonPrimitive("less_than_or_equal")
            NutrientQualifier.GreaterThan -> JsonPrimitive("greater_than")
            NutrientQualifier.GreaterThanOrEqual -> JsonPrimitive("greater_than_or_equal")
            NutrientQualifier.Approximate -> JsonPrimitive("approximate")
            is NutrientQualifier.Other -> otherLabel(value.label)
        }
        (encoder as JsonEncoder).encodeJsonElement(element)
    }
}

@Serializable
data class NutritionSource @JvmOverloads constructor(
    val name: String? = null,
    @Serializable(with = UnsignedCountSerializer::class) val index: BigInteger? = null,
    val reference: String? = null,
)

@Serializable
data class NutrientAmount @JvmOverloads constructor(
    @Serializable(with = NonNegativeDoubleSerializer::class) val value: Double,
    val unit: MeasurementUnit,
    val kind: NutrientValueKind = NutrientValueKind.UNKNOWN,
    @SerialName("original_kind") val originalKind: NutrientValueKind? = null,
    val source: NutritionSource? = null,
    val qualifier: NutrientQualifier? = null,
) {
    init {
        require(value.isFinite() && value >= 0.0) { "OpenFood nutrient value must be finite and nonnegative" }
    }
}

internal object NutrientMapSerializer : KSerializer<Map<String, NutrientAmount>> {
    private val wire = MapSerializer(String.serializer(), NutrientAmount.serializer().nullable)
    override val descriptor = wire.descriptor

    override fun deserialize(decoder: Decoder): Map<String, NutrientAmount> =
        wire.deserialize(decoder).mapNotNull { (id, amount) -> amount?.let { id to it } }.toMap()

    override fun serialize(encoder: Encoder, value: Map<String, NutrientAmount>) = wire.serialize(encoder, value)
}

@Serializable
data class NutritionSet @JvmOverloads constructor(
    @Serializable(with = NutrientMapSerializer::class) val nutrients: Map<String, NutrientAmount>,
    @Serializable(with = NullableNonNegativeDoubleSerializer::class) val amount: Double? = null,
    val unit: MeasurementUnit? = null,
    val basis: NutritionBasis = NutritionBasis.UNKNOWN,
    val preparation: PreparationState = PreparationState.Unknown,
    val source: NutritionSource? = null,
    @SerialName("serving_id") val servingId: String? = null,
    @SerialName("provider_recommended") val providerRecommended: Boolean = false,
) {
    init {
        if (amount != null) {
            require(amount.isFinite() && amount >= 0.0) { "OpenFood reference amount must be finite and nonnegative" }
        }
    }

    operator fun get(nutrient: StandardNutrient): NutrientAmount? = nutrients[nutrient.code]
    operator fun get(id: String): NutrientAmount? = nutrients[id]

    val energyKcal: NutrientAmount? get() = this[StandardNutrient.ENERGY_KCAL]
    val energyKj: NutrientAmount? get() = this[StandardNutrient.ENERGY_KJ]
    val energyAtwaterGeneral: NutrientAmount? get() = this[StandardNutrient.ENERGY_ATWATER_GENERAL]
    val energyAtwaterSpecific: NutrientAmount? get() = this[StandardNutrient.ENERGY_ATWATER_SPECIFIC]
    val protein: NutrientAmount? get() = this[StandardNutrient.PROTEIN]
    val fat: NutrientAmount? get() = this[StandardNutrient.FAT]
    val saturatedFat: NutrientAmount? get() = this[StandardNutrient.SATURATED_FAT]
    val cholesterol: NutrientAmount? get() = this[StandardNutrient.CHOLESTEROL]
    val carbohydrates: NutrientAmount? get() = this[StandardNutrient.CARBOHYDRATES]
    val carbohydrateByDifference: NutrientAmount? get() = this[StandardNutrient.CARBOHYDRATE_BY_DIFFERENCE]
    val sugars: NutrientAmount? get() = this[StandardNutrient.SUGARS]
    val fiber: NutrientAmount? get() = this[StandardNutrient.FIBER]
    val salt: NutrientAmount? get() = this[StandardNutrient.SALT]
    val sodium: NutrientAmount? get() = this[StandardNutrient.SODIUM]
    val alcohol: NutrientAmount? get() = this[StandardNutrient.ALCOHOL]
    val calcium: NutrientAmount? get() = this[StandardNutrient.CALCIUM]
    val iron: NutrientAmount? get() = this[StandardNutrient.IRON]
    val magnesium: NutrientAmount? get() = this[StandardNutrient.MAGNESIUM]
    val phosphorus: NutrientAmount? get() = this[StandardNutrient.PHOSPHORUS]
    val potassium: NutrientAmount? get() = this[StandardNutrient.POTASSIUM]
    val vitaminB12: NutrientAmount? get() = this[StandardNutrient.VITAMIN_B12]
    val vitaminC: NutrientAmount? get() = this[StandardNutrient.VITAMIN_C]
}

@Serializable
data class Nutrition(val sets: List<NutritionSet>) {
    val per100g: NutritionSet?
        get() = preferred { it.basis == NutritionBasis.STANDARD_AMOUNT && it.amount == 100.0 && it.unit == MeasurementUnit.GRAM }

    val per100ml: NutritionSet?
        get() = preferred { it.basis == NutritionBasis.STANDARD_AMOUNT && it.amount == 100.0 && it.unit == MeasurementUnit.MILLILITER }

    val perServing: NutritionSet?
        get() = preferred { it.basis == NutritionBasis.SERVING }

    fun serving(id: String): NutritionSet? =
        preferred { it.basis == NutritionBasis.SERVING && it.servingId == id }

    private inline fun preferred(matches: (NutritionSet) -> Boolean): NutritionSet? {
        var first: NutritionSet? = null
        for (set in sets) {
            if (!matches(set)) continue
            if (set.providerRecommended) return set
            if (first == null) first = set
        }
        return first
    }
}
