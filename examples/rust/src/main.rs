use std::sync::Arc;

use openfood::{
    CancellationToken, ClientConfig, Food, FoodDetails, FoodIdentity, FoodProvider, OpenFoodClient,
    Provenance, ProviderCapabilities, ProviderRef, QueryOptions, SdkError, SearchRequest,
    Timestamp, async_trait,
    provider::{ProviderOptions, ProviderSearchPage, ProviderSearchRequest},
};

struct PantryProvider;

#[async_trait]
impl FoodProvider for PantryProvider {
    fn id(&self) -> &str {
        "pantry"
    }

    fn capabilities(&self) -> ProviderCapabilities {
        ProviderCapabilities {
            text_search: true,
            ..ProviderCapabilities::default()
        }
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        _: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        if !"oats".contains(&request.query.to_ascii_lowercase()) {
            return Ok(ProviderSearchPage::default());
        }
        let identity = FoodIdentity::new(self.id(), "pantry-oats", None).unwrap();
        let oats = Food::new(
            identity,
            "Oats",
            Provenance::new(Timestamp::UNIX_EPOCH),
            FoodDetails::default(),
        )
        .unwrap();
        Ok(ProviderSearchPage {
            foods: vec![oats],
            total_count: Some(1),
            ..ProviderSearchPage::default()
        })
    }
}

fn main() -> Result<(), SdkError> {
    futures::executor::block_on(async {
        let provider: ProviderRef = Arc::new(PantryProvider);
        let client = OpenFoodClient::with_providers(ClientConfig::default(), [provider])?;
        let page = client
            .search(
                SearchRequest {
                    query: "oats".into(),
                    options: QueryOptions::default(),
                },
                &CancellationToken::new(),
            )
            .await?;
        for group in page.result().items() {
            let food = group.primary();
            println!("{} [{}]", food.name(), food.identity().provider_id());
        }
        client.close().await;
        Ok(())
    })
}
