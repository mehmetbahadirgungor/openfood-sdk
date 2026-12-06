#![cfg(not(target_arch = "wasm32"))]

use std::{num::NonZeroU32, sync::Arc, time::Duration};

use openfood_core::{
    CircuitBreakerConfig, ClientConfig, OpenFoodClient, ResilienceConfig, RetryConfig,
};
use openfood_off::OpenFoodFacts;
use openfood_provider::{CancellationToken, ProviderRef};
use openfood_types::{
    BarcodeRequest, BatchItemOutcome, BatchRequest, DataProfile, ErrorCode, Gtin, IdRequest,
    NutritionBasis, ProviderOutcome, QueryOptions, SearchRequest, StandardNutrient, Unit,
};
use openfood_usda::UsdaProvider;
use serde_json::Value;

fn expected() -> Value {
    let path = std::env::var("OPENFOOD_COMPAT_EXPECTED")
        .unwrap_or_else(|_| "tests/compatibility/expected.json".into());
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

fn base_url() -> String {
    std::env::var("OPENFOOD_COMPAT_BASE_URL").expect("OPENFOOD_COMPAT_BASE_URL must be set")
}

fn client_with(providers: Vec<ProviderRef>) -> OpenFoodClient {
    let resilience = ResilienceConfig::new(
        Duration::from_secs(10),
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
        providers,
    )
    .unwrap()
}

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
}

#[test]
#[ignore = "driven by scripts/test/compatibility.sh"]
fn cross_language_compatibility_contract() {
    let exp = expected();
    let base = base_url();
    let token = CancellationToken::new();

    runtime().block_on(async {
        let off: ProviderRef = Arc::new(
            OpenFoodFacts::with_endpoints(
                "OpenFood Compatibility/0.1 (contact@example.invalid)",
                &format!("{base}/off"),
                &format!("{base}/off"),
            )
            .unwrap(),
        );
        let usda: ProviderRef =
            Arc::new(UsdaProvider::with_proxy(&format!("{base}/usda/fdc/v1")).unwrap());
        let client = client_with(vec![off, usda]);

        // 1. Positive OFF barcode retrieval
        let gtin = Gtin::parse(exp["off_barcode"].as_str().unwrap()).unwrap();
        let off_barcode = client
            .get_by_barcode(
                BarcodeRequest {
                    gtin,
                    options: QueryOptions {
                        providers: Some(vec!["off".into()]),
                        profile: Some(DataProfile::Nutrition),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        assert!(
            !off_barcode.items().is_empty(),
            "OFF barcode lookup returned no items; provider_results = {:?}",
            off_barcode.provider_results()
        );
        let off_food = &off_barcode.items()[0].primary();
        assert_eq!(off_food.identity().provider_id(), "off");
        assert_eq!(off_food.name(), exp["off_name"].as_str().unwrap());
        assert_eq!(
            off_food.provenance().license.as_deref(),
            Some(exp["off_license"].as_str().unwrap())
        );
        let per_100g = off_food.nutrition().unwrap().per_100g().unwrap();
        assert_eq!(per_100g.basis(), NutritionBasis::StandardAmount);
        assert_eq!(per_100g.unit(), Some(&Unit::new("g").unwrap()));
        assert_eq!(
            per_100g
                .get_standard(StandardNutrient::Protein)
                .unwrap()
                .value(),
            exp["off_protein_g"].as_f64().unwrap()
        );
        assert_eq!(
            per_100g
                .get_standard(StandardNutrient::EnergyKcal)
                .unwrap()
                .value(),
            exp["off_energy_kcal"].as_f64().unwrap()
        );
        assert_eq!(
            per_100g
                .get_standard(StandardNutrient::EnergyKj)
                .unwrap()
                .value(),
            exp["off_energy_kj"].as_f64().unwrap()
        );

        // 2. Positive USDA ID & Batch retrieval
        let usda_lookup = client
            .get_by_id(
                IdRequest {
                    provider_id: "usda".into(),
                    external_id: exp["usda_id"].as_str().unwrap().into(),
                    options: QueryOptions {
                        profile: Some(DataProfile::Nutrition),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        let usda_food = &usda_lookup.items()[0].primary();
        assert_eq!(usda_food.identity().provider_id(), "usda");
        assert_eq!(usda_food.name(), exp["usda_name"].as_str().unwrap());
        assert_eq!(
            usda_food.provenance().license.as_deref(),
            Some(exp["usda_license"].as_str().unwrap())
        );
        let usda_set = usda_food.nutrition().unwrap().per_100g().unwrap();
        assert_eq!(
            usda_set
                .get_standard(StandardNutrient::Protein)
                .unwrap()
                .value(),
            exp["usda_protein_g"].as_f64().unwrap()
        );
        assert!(usda_set.get_standard(StandardNutrient::Fat).is_none());
        assert!(
            usda_set
                .get_standard(StandardNutrient::EnergyKcal)
                .is_none()
        );
        assert_eq!(
            usda_set.energy_atwater_general().unwrap().value(),
            exp["usda_energy_atwater_general"].as_f64().unwrap()
        );
        assert_eq!(
            usda_set.energy_atwater_specific().unwrap().value(),
            exp["usda_energy_atwater_specific"].as_f64().unwrap()
        );

        let batch = client
            .get_batch(
                BatchRequest {
                    provider_id: "usda".into(),
                    external_ids: vec![exp["usda_batch_id"].as_str().unwrap().into()],
                    options: QueryOptions::default(),
                },
                &token,
            )
            .await
            .unwrap();
        let found = match batch.items()[0].outcome() {
            BatchItemOutcome::Found { food } => food,
            other => panic!("expected Found for USDA batch item, got {other:?}"),
        };
        assert_eq!(found.name(), exp["usda_batch_name"].as_str().unwrap());

        // 3. Multi-provider search across OFF and USDA
        let page = client
            .search(
                SearchRequest {
                    query: exp["search_query"].as_str().unwrap().into(),
                    options: QueryOptions {
                        page_size: NonZeroU32::new(5),
                        ..QueryOptions::default()
                    },
                },
                &token,
            )
            .await
            .unwrap();
        assert!(page.result().items().len() >= 2);
        assert!(
            page.result()
                .provider_results()
                .iter()
                .all(|r| !matches!(r.outcome(), ProviderOutcome::Failed { .. }))
        );
        assert!(
            page.result()
                .items()
                .iter()
                .any(|g| g.primary().identity().provider_id() == "off")
                && page
                    .result()
                    .items()
                    .iter()
                    .any(|g| g.primary().identity().provider_id() == "usda")
        );
        client.close().await;

        // 4. Error taxonomy (429 + Retry-After, 503, 200 invalid JSON)
        for (prefix, expected_code, expected_retry) in [
            ("err-429", ErrorCode::RateLimit, Some(5000)),
            ("err-503", ErrorCode::ProviderUnavailable, None),
            ("err-parse", ErrorCode::Parse, None),
        ] {
            let err_client = client_with(vec![Arc::new(
                OpenFoodFacts::with_endpoints(
                    "OpenFood Compatibility/0.1 (contact@example.invalid)",
                    &format!("{base}/{prefix}"),
                    &format!("{base}/{prefix}"),
                )
                .unwrap(),
            )]);
            let res = err_client
                .get_by_barcode(
                    BarcodeRequest {
                        gtin: Gtin::parse(exp["off_barcode"].as_str().unwrap()).unwrap(),
                        options: QueryOptions::default(),
                    },
                    &token,
                )
                .await
                .unwrap();
            match res.provider_results()[0].outcome() {
                ProviderOutcome::Failed { error } => {
                    assert_eq!(error.code(), expected_code);
                    assert_eq!(error.details().retry_after_millis, expected_retry);
                }
                other => panic!("expected Failed for {prefix}, got {other:?}"),
            }
            err_client.close().await;
        }
    });
}
