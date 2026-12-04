# OpenFood Rust SDK

Use `openfood` to search and look up foods through providers registered with
an `OpenFoodClient`. The SDK packages for Open Food Facts (`openfood-off`)
and USDA FoodData Central (`openfood-usda`) are independent dependencies.
Custom providers implement `FoodProvider` with the same typed requests and
results. See `openfood::provider` for capability and transport contracts.

```rust
use openfood::{CancellationToken, OpenFoodClient, QueryOptions, SdkError, SearchRequest};

async fn search(client: &OpenFoodClient) -> Result<(), SdkError> {
    let cancel = CancellationToken::new();
    let page = client.search(SearchRequest {
        query: "oats".into(),
        options: QueryOptions::default(),
    }, &cancel).await?;

    for group in page.result().items() {
        println!("{}", group.primary().name());
    }
    for outcome in page.result().provider_results() {
        if let Some(error) = outcome.outcome().error() {
            println!("{}: {}", outcome.provider_id(), error.code().as_str());
        }
    }
    Ok(())
}
```

Create a client with `OpenFoodClient::new(ClientConfig::default())` or pass
`ProviderRef` instances to `OpenFoodClient::with_providers`. Providers are
held by `Arc` on native targets and by `Rc` on browser WebAssembly. Native
HTTPS operations use a Tokio runtime. Local providers can run without a
network runtime. Call `close().await` to release the client's resources.

The default profile returns identity, name, brands and provenance. Choose
`DataProfile::Nutrition` for nutrient sets and serving information. Use
`get_by_barcode`, `get_by_id` and `get_batch` for typed lookup results,
and `SearchPage::next_page` to fetch additional pages on demand.
