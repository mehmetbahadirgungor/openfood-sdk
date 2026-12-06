package org.openfood.sdk.usda

import java.net.URI
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.openfood.sdk.JavaOpenFoodClient
import org.openfood.sdk.OpenFoodClient
import org.openfood.sdk.PackagedProviderLibrary
import org.openfood.sdk.ProviderPolicy

class UsdaProvider private constructor(private val configuration: Configuration) {
    constructor(apiKey: String) : this(Configuration("api_key", apiKey = apiKey))

    @JvmOverloads
    fun register(client: OpenFoodClient, policy: ProviderPolicy? = null) =
        client.registerNativeProvider("usda", library, Json.encodeToString(configuration), policy)

    @JvmOverloads
    fun register(client: JavaOpenFoodClient, policy: ProviderPolicy? = null) =
        client.registerNativeProvider("usda", library, Json.encodeToString(configuration), policy)

    override fun toString(): String = "UsdaProvider"

    @Serializable
    private data class Configuration(
        val access: String,
        @SerialName("api_key") val apiKey: String? = null,
        @SerialName("base_url") val baseUrl: String? = null,
    )

    companion object {
        private val library = PackagedProviderLibrary("openfood_usda_native", UsdaProvider::class.java)

        @JvmStatic
        fun withProxy(baseUrl: URI) = UsdaProvider(Configuration("proxy", baseUrl = baseUrl.toString()))
    }
}
