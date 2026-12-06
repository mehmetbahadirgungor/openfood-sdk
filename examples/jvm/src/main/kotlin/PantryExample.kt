import kotlinx.coroutines.runBlocking
import org.openfood.sdk.Food
import org.openfood.sdk.FoodIdentity
import org.openfood.sdk.FoodProvider
import org.openfood.sdk.OpenFoodClient
import org.openfood.sdk.Provenance
import org.openfood.sdk.ProviderCapabilities
import org.openfood.sdk.ProviderContext
import org.openfood.sdk.ProviderSearchPage
import org.openfood.sdk.ProviderSearchRequest

private class Pantry : FoodProvider {
    override val id = "pantry"
    override val capabilities = ProviderCapabilities(textSearch = true)
    private val foods = listOf(
        Food(FoodIdentity("pantry", "rolled-oats"), "Rolled oats", Provenance("2026-01-01T00:00:00Z")),
        Food(FoodIdentity("pantry", "brown-rice"), "Brown rice", Provenance("2026-01-01T00:00:00Z")),
    )

    override suspend fun search(
        request: ProviderSearchRequest,
        context: ProviderContext,
    ): ProviderSearchPage {
        val query = request.query.lowercase()
        val matches = foods.filter { query in it.name.lowercase() }
        return ProviderSearchPage(
            foods = matches.take(request.pageSize.toInt()),
            totalCount = matches.size.toBigInteger(),
        )
    }
}

fun main() = runBlocking {
    val client = OpenFoodClient(providers = listOf(Pantry()))
    try {
        client.search("oats").use { page ->
            for (group in page.result.items) {
                println("${group.primary.name} (${group.primary.identity.providerId})")
            }
        }
    } finally {
        client.close()
    }
}
