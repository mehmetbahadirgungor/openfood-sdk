package org.openfood.sdk.off

import java.net.URI
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.openfood.sdk.JavaOpenFoodClient
import org.openfood.sdk.OpenFoodClient
import org.openfood.sdk.PackagedProviderLibrary
import org.openfood.sdk.ProviderPolicy

/** Supply the application name, version and contact address or URL in the user agent. */
class OpenFoodFactsProvider @JvmOverloads constructor(userAgent: String, endpoints: Endpoints? = null) {
    class Endpoints(val productBase: URI, val searchBase: URI)

    private val configuration = Configuration(userAgent, endpoints?.let {
        EndpointConfiguration(it.productBase.toString(), it.searchBase.toString())
    })

    @JvmOverloads
    fun register(client: OpenFoodClient, policy: ProviderPolicy? = null) =
        client.registerNativeProvider("off", library, Json.encodeToString(configuration), policy)

    @JvmOverloads
    fun register(client: JavaOpenFoodClient, policy: ProviderPolicy? = null) =
        client.registerNativeProvider("off", library, Json.encodeToString(configuration), policy)

    @Serializable
    private data class Configuration(@SerialName("user_agent") val userAgent: String, val endpoints: EndpointConfiguration? = null)

    @Serializable
    private data class EndpointConfiguration(
        @SerialName("product_base") val productBase: String,
        @SerialName("search_base") val searchBase: String,
    )

    private companion object {
        val library = PackagedProviderLibrary("openfood_off_native", OpenFoodFactsProvider::class.java)
    }
}
