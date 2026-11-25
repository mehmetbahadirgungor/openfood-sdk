package poc

import kotlinx.coroutines.runBlocking
import poc.providers.OffProvider
import poc.providers.UsdaProvider
import uniffi.openfood_poc_uniffi.Client

fun verifyMavenKotlinProviders() = runBlocking {
    Client().use { client ->
        check(OffProvider.register(client))
        check(UsdaProvider.register(client))
        check(client.search("off", "apple") == "off:apple")
        check(client.search("usda", "süt") == "usda:süt")
    }
    println("PASS independent Maven provider JARs share one Kotlin UniFFI client")
}

fun main() = verifyMavenKotlinProviders()
