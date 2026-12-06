import OpenFood

final class Pantry: FoodProvider {
    let id = "pantry"
    let capabilities = ProviderCapabilities(textSearch: true)
    private let foods = [
        Food(
            identity: FoodIdentity(providerId: "pantry", externalId: "rolled-oats"),
            name: "Rolled oats",
            provenance: Provenance(retrievedAt: "2026-01-01T00:00:00Z")
        ),
        Food(
            identity: FoodIdentity(providerId: "pantry", externalId: "brown-rice"),
            name: "Brown rice",
            provenance: Provenance(retrievedAt: "2026-01-01T00:00:00Z")
        ),
    ]

    func search(
        _ request: ProviderSearchRequest,
        context: ProviderContext
    ) async throws -> ProviderSearchPage {
        let query = request.query.lowercased()
        let matches = foods.filter { $0.name.lowercased().contains(query) }
        return ProviderSearchPage(
            foods: Array(matches.prefix(Int(request.pageSize))),
            totalCount: UInt64(matches.count)
        )
    }
}

@main
struct PantryExample {
    static func main() async throws {
        let client = try OpenFoodClient(providers: [Pantry()])
        do {
            let page = try await client.search("oats")
            for group in page.result.items {
                print("\(group.primary.name) (\(group.primary.identity.providerId))")
            }
            await client.close()
        } catch {
            await client.close()
            throw error
        }
    }
}
