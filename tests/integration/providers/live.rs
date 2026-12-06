#![cfg(not(target_arch = "wasm32"))]

use std::{num::NonZeroU32, sync::Arc, time::Duration};

use http::{HeaderMap, Method, StatusCode};
use openfood_core::{
    CircuitBreakerConfig, ClientConfig, OpenFoodClient, ResilienceConfig, RetryConfig,
};
use openfood_off::OpenFoodFacts;
use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, ProviderRef, async_trait,
};
use openfood_types::{
    BarcodeRequest, BatchItemOutcome, BatchRequest, DataProfile, IdRequest, ProviderResult,
    QueryOptions, SdkError, SearchRequest,
};
use openfood_usda::UsdaProvider;

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
}

fn client(provider: ProviderRef) -> OpenFoodClient {
    let resilience = ResilienceConfig::new(
        Duration::from_secs(25),
        RetryConfig::disabled(),
        CircuitBreakerConfig::default(),
        None,
    )
    .unwrap();
    OpenFoodClient::with_providers(
        ClientConfig {
            resilience,
            ..ClientConfig::default()
        },
        [provider],
    )
    .unwrap()
}

fn successful(outcomes: &[ProviderResult]) {
    assert_eq!(outcomes.len(), 1);
    if let Some(error) = outcomes[0].outcome().error() {
        panic!(
            "provider {} failed with code {} and status {:?}",
            outcomes[0].provider_id(),
            error.code().as_str(),
            error.details().http_status
        );
    }
}

struct FixtureTransport;

#[async_trait]
impl HttpTransport for FixtureTransport {
    async fn send(
        &self,
        request: HttpRequest,
        _: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        assert_eq!(request.method(), Method::POST);
        let body: &[u8] = match request.url().host_str() {
            Some("search.openfoodfacts.org") => br#"{"hits":[{"code":"custom-oats","product_name":"Oats"}],"page":1,"page_count":1,"count":1,"is_count_exact":true}"#,
            Some("usda.example.test") => br#"{"foods":[{"fdcId":101,"description":"Oats","dataType":"Foundation"}],"currentPage":1,"totalPages":1,"totalHits":1}"#,
            _ => panic!("unrecognized fixture endpoint"),
        };
        Ok(HttpResponse::new(
            StatusCode::OK,
            HeaderMap::new(),
            body.to_vec(),
        ))
    }
}

#[test]
fn independent_provider_crates_share_a_core_registry() {
    runtime().block_on(async {
        let providers: [ProviderRef; 2] = [
            Arc::new(
                OpenFoodFacts::new(
                    "OpenFoodSDK/0.1.0 (https://github.com/mehmetbahadirgungor/openfood-sdk)",
                )
                .unwrap(),
            ),
            Arc::new(UsdaProvider::with_proxy("https://usda.example.test/fdc/v1").unwrap()),
        ];
        let client = OpenFoodClient::with_providers(
            ClientConfig {
                transport: Some(Arc::new(FixtureTransport)),
                ..ClientConfig::default()
            },
            providers,
        )
        .unwrap();
        let token = CancellationToken::new();
        let request = SearchRequest {
            query: "oats".into(),
            options: QueryOptions::default(),
        };
        let page = client.search(request.clone(), &token).await.unwrap();
        let result = page.result();
        assert_eq!(result.items().len(), 2);
        assert_eq!(result.provider_results().len(), 2);
        assert!(
            result
                .provider_results()
                .iter()
                .all(|result| result.outcome().error().is_none())
        );
        let mut sources: Vec<_> = result
            .items()
            .iter()
            .map(|group| group.primary().identity().provider_id())
            .collect();
        sources.sort_unstable();
        assert_eq!(sources, ["off", "usda"]);
        client.remove_provider("off").unwrap();
        let page = client.search(request, &token).await.unwrap();
        successful(page.result().provider_results());
        assert_eq!(page.result().items().len(), 1);
        assert_eq!(
            page.result().items()[0].primary().identity().provider_id(),
            "usda"
        );
        client.close().await;
    });
}

#[test]
#[ignore = "makes two live Open Food Facts reads"]
fn live_off_search_and_product() {
    runtime().block_on(async {
        let user_agent = std::env::var("OPENFOOD_OFF_USER_AGENT").unwrap_or_else(|_| {
            "OpenFoodSDK/0.1.0 (https://github.com/mehmetbahadirgungor/openfood-sdk)".to_string()
        });
        let provider = OpenFoodFacts::new(&user_agent).unwrap();
        let client = client(Arc::new(provider));
        let token = CancellationToken::new();
        let search = client
            .search(
                SearchRequest {
                    query: "Nutella".into(),
                    options: QueryOptions {
                        page_size: NonZeroU32::new(1),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        successful(search.result().provider_results());
        assert!(
            !search.result().items().is_empty(),
            "OFF search returned no records"
        );

        let gtin = "3017620422003".parse().unwrap();
        let lookup = client
            .get_by_barcode(
                BarcodeRequest {
                    gtin,
                    options: QueryOptions {
                        profile: Some(DataProfile::Nutrition),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        successful(lookup.provider_results());
        let record = lookup.items()[0].primary();
        assert_eq!(record.identity().provider_id(), "off");
        assert!(record.provenance().license.is_some());
        assert!(record.nutrition().is_some());
        client.close().await;
    });
}

#[test]
#[ignore = "requires USDA_API_KEY and makes three live FoodData Central reads"]
fn live_usda_search_detail_and_native_batch() {
    let key =
        std::env::var("USDA_API_KEY").expect("USDA_API_KEY is required for this ignored test");
    runtime().block_on(async {
        let client = client(Arc::new(UsdaProvider::new(key).unwrap()));
        let token = CancellationToken::new();
        let search = client
            .search(
                SearchRequest {
                    query: "apple".into(),
                    options: QueryOptions {
                        page_size: NonZeroU32::new(2),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        successful(search.result().provider_results());
        assert!(
            !search.result().items().is_empty(),
            "USDA search returned no records"
        );

        let known = "171688".to_owned();
        let lookup = client
            .get_by_id(
                IdRequest {
                    provider_id: "usda".into(),
                    external_id: known.clone(),
                    options: QueryOptions {
                        profile: Some(DataProfile::Nutrition),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        successful(lookup.provider_results());
        let record = lookup.items()[0].primary();
        assert_eq!(record.identity().provider_id(), "usda");
        assert_eq!(record.provenance().license.as_deref(), Some("CC0-1.0"));
        assert!(record.nutrition().is_some());

        let search_id = search.result().items()[0]
            .primary()
            .identity()
            .external_id()
            .to_owned();
        let batch = client
            .get_batch(
                BatchRequest {
                    provider_id: "usda".into(),
                    external_ids: vec![known.clone(), search_id.clone()],
                    options: QueryOptions::default(),
                },
                &token,
            )
            .await
            .unwrap();
        assert_eq!(batch.items().len(), 2);
        assert_eq!(batch.items()[0].external_id(), known);
        assert_eq!(batch.items()[1].external_id(), search_id);
        assert!(
            batch
                .items()
                .iter()
                .all(|item| matches!(item.outcome(), BatchItemOutcome::Found { .. })),
            "USDA native batch did not return both records"
        );
        client.close().await;
    });
}

#[test]
#[ignore = "requires USDA_API_KEY and makes a bounded live branded-food search"]
fn live_usda_exact_barcode() {
    let key =
        std::env::var("USDA_API_KEY").expect("USDA_API_KEY is required for this ignored test");
    runtime().block_on(async {
        let client = client(Arc::new(UsdaProvider::new(key).unwrap()));
        // A Branded UPC from the official FoodData Central OpenAPI examples.
        let gtin: openfood_types::Gtin = "077034085228".parse().unwrap();
        let result = client
            .get_by_barcode(
                BarcodeRequest {
                    gtin: gtin.clone(),
                    options: QueryOptions::default(),
                },
                &CancellationToken::new(),
            )
            .await
            .unwrap();
        successful(result.provider_results());
        assert!(
            !result.items().is_empty(),
            "the documented USDA barcode returned no verified records"
        );
        assert!(
            result
                .items()
                .iter()
                .all(|group| group.primary().gtin() == Some(&gtin))
        );
        client.close().await;
    });
}
