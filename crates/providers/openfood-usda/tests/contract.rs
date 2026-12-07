#![cfg(not(target_arch = "wasm32"))]

use std::{
    collections::VecDeque,
    num::NonZeroU32,
    sync::{Arc, Mutex},
    time::Duration,
};

use futures::executor::block_on;
use http::{HeaderMap, HeaderValue, Method, StatusCode, header::RETRY_AFTER};
use openfood_provider::{
    CancellationToken, FoodProvider, HttpRequest, HttpResponse, HttpTransport, ProviderCursor,
    ProviderOptions, ProviderSearchRequest, async_trait,
};
use openfood_types::{
    BatchItemOutcome, DataProfile, ErrorCode, FoodProjection, NutrientQualifier, NutrientValueKind,
    PreparationState, SdkError, SearchFilters, Unit,
};
use openfood_usda::UsdaProvider;
use serde_json::{Value, json};

const FOUNDATION: &str = include_str!("../../../../tests/fixtures/usda/foundation-detail.json");
const BRANDED: &str = include_str!("../../../../tests/fixtures/usda/branded-detail.json");
const FIRST_PAGE: &str = include_str!("../../../../tests/fixtures/usda/search-first.json");
const BATCH: &str = include_str!("../../../../tests/fixtures/usda/batch.json");

struct Fixture {
    requests: Mutex<Vec<HttpRequest>>,
    replies: Mutex<VecDeque<Result<HttpResponse, SdkError>>>,
}

#[async_trait]
impl HttpTransport for Fixture {
    async fn send(
        &self,
        request: HttpRequest,
        _: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        self.requests.lock().unwrap().push(request);
        self.replies
            .lock()
            .unwrap()
            .pop_front()
            .expect("an expected synthetic reply")
    }
}

fn response(status: StatusCode, body: &str) -> Result<HttpResponse, SdkError> {
    Ok(HttpResponse::new(
        status,
        HeaderMap::new(),
        body.as_bytes().to_vec(),
    ))
}

fn prepared(
    replies: impl IntoIterator<Item = Result<HttpResponse, SdkError>>,
) -> (ProviderOptions, Arc<Fixture>) {
    let fixture = Arc::new(Fixture {
        requests: Mutex::new(Vec::new()),
        replies: Mutex::new(replies.into_iter().collect()),
    });
    (
        ProviderOptions {
            transport: Some(fixture.clone()),
            ..ProviderOptions::default()
        },
        fixture,
    )
}

fn search_request() -> ProviderSearchRequest {
    ProviderSearchRequest {
        query: "oats".into(),
        page_size: NonZeroU32::new(2).unwrap(),
        cursor: None,
        filters: SearchFilters::default(),
    }
}

fn body(request: &HttpRequest) -> Value {
    serde_json::from_slice(request.body().unwrap()).unwrap()
}

fn requested_ids(ids: &[&str]) -> Vec<String> {
    ids.iter().map(|id| (*id).into()).collect()
}

#[test]
fn credentials_are_scoped_and_demo_quotas_are_shared() {
    let direct = UsdaProvider::new("fixture-only-token").unwrap();
    assert_eq!(direct.id(), "usda");
    let capabilities = direct.capabilities();
    assert!(
        capabilities.text_search
            && capabilities.barcode_lookup
            && capabilities.batch_lookup
            && capabilities.id_lookup
            && capabilities.pagination
    );
    assert!(!capabilities.upstream_field_selection);
    assert_eq!(capabilities.max_page_size.unwrap().get(), 200);
    assert_eq!(capabilities.max_batch_size.unwrap().get(), 20);
    assert!(
        capabilities.restrictions.allow_raw_data
            && capabilities.restrictions.allow_extensions
            && capabilities.restrictions.allow_caching
    );
    assert!(direct.limits().shared_http);
    assert_eq!(direct.limits().quota.unwrap().max_attempts.get(), 1_000);
    assert_eq!(
        direct.limits().remaining_quota_window,
        Some(Duration::from_secs(3_600))
    );
    assert!(direct.limits().endpoint_quotas.is_empty());
    let demo_limits = UsdaProvider::new("DEMO_KEY").unwrap().limits();
    assert_eq!(demo_limits.quota.unwrap().max_attempts.get(), 30);
    assert_eq!(demo_limits.endpoint_quotas["fdc"].max_attempts.get(), 50);
    assert_eq!(
        demo_limits.endpoint_quotas["fdc"].window,
        Duration::from_secs(86_400)
    );

    let (options, fixture) = prepared([response(StatusCode::NOT_FOUND, "private server content")]);
    assert_eq!(block_on(direct.get_by_id("90001", &options)), Ok(None));
    let requests = fixture.requests.lock().unwrap();
    let request = &requests[0];
    assert_eq!(request.method(), Method::GET);
    assert_eq!(request.url().host_str(), Some("api.nal.usda.gov"));
    assert_eq!(request.url().path(), "/fdc/v1/food/90001");
    assert!(request.url().query().is_none());
    let key_header = request.headers().get("x-api-key").unwrap();
    assert_eq!(key_header, "fixture-only-token");
    assert!(key_header.is_sensitive());
    assert_eq!(request.quota_scope(), Some("fdc"));
    assert!(!format!("{direct:?} {request:?}").contains("fixture-only-token"));

    for key in ["", " padded", "invalid\0key"] {
        assert_eq!(
            UsdaProvider::new(key).unwrap_err().code(),
            ErrorCode::Authentication
        );
    }
    for base in [
        "http://proxy.example",
        "not-a-url",
        "https://user:pass@proxy.example",
        "https://proxy.example/?key=value",
        "https://proxy.example/#fragment",
        "https://api.nal.usda.gov/fdc/v1",
        "https://api.nal.usda.gov./fdc/v1",
    ] {
        assert_eq!(
            UsdaProvider::with_proxy(base).unwrap_err().code(),
            ErrorCode::InvalidRequest
        );
    }
}

#[test]
fn search_paginates_with_text_shapes_and_preserves_partial_data() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/lookup/fdc/v1/").unwrap();
    let (mut options, fixture) = prepared([
        response(StatusCode::OK, FIRST_PAGE),
        response(
            StatusCode::OK,
            r#"{"foods":[],"currentPage":2,"totalHits":3}"#,
        ),
    ]);
    options.projection = FoodProjection::new(DataProfile::Full, None, None, false, true);
    let mut request = search_request();
    let first = block_on(provider.search(&request, &options)).unwrap();
    assert_eq!(first.foods.len(), 1);
    assert_eq!(first.total_count, Some(3));
    assert_eq!(first.partial_error.unwrap().code(), ErrorCode::Parse);
    assert_eq!(
        first.foods[0].details().raw_data.as_ref().unwrap().as_str(),
        FIRST_PAGE
    );
    assert_eq!(
        first.foods[0].details().categories.as_deref().unwrap(),
        ["Cereal Grains and Pasta"]
    );
    let set = first.foods[0].nutrition().unwrap().per_100g().unwrap();
    assert_eq!(
        set.vitamin_b12().unwrap().kind(),
        NutrientValueKind::Estimated
    );
    assert_eq!(set.vitamin_b12().unwrap().unit(), &Unit::MICROGRAM);
    assert_eq!(set.alcohol().unwrap().value(), 0.0);
    assert_eq!(set.saturated_fat().unwrap().value(), 0.6);
    assert_eq!(set.fiber().unwrap().value(), 2.1);
    assert_eq!(set.calcium().unwrap().value(), 2.4);
    assert_eq!(
        set.get("usda:number:997.3").unwrap().unit(),
        &Unit::KILOJOULE
    );

    request.cursor = first.next_cursor;
    let second = block_on(provider.search(&request, &options)).unwrap();
    assert!(second.foods.is_empty() && second.next_cursor.is_none());
    let requests = fixture.requests.lock().unwrap();
    assert_eq!(requests.len(), 2);
    for (index, sent) in requests.iter().enumerate() {
        assert_eq!(sent.method(), Method::POST);
        assert_eq!(sent.url().path(), "/lookup/fdc/v1/foods/search");
        assert!(sent.url().query().is_none() && sent.is_retry_safe());
        assert_eq!(
            body(sent),
            json!({ "query":"oats", "dataType":["Foundation","SR Legacy","Branded","Survey (FNDDS)"], "pageSize":2, "pageNumber":index + 1 })
        );
    }
}

#[test]
fn foundation_details_distinguish_methods_qualifiers_and_missing_measurements() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let (mut options, _) = prepared([response(StatusCode::OK, FOUNDATION)]);
    options.projection = FoodProjection::new(DataProfile::Full, None, None, true, false);
    let food = block_on(provider.get_by_id("90001", &options))
        .unwrap()
        .unwrap();
    assert_eq!(food.identity().external_id(), "90001");
    assert_eq!(
        food.provenance().source_url.as_deref(),
        Some("https://fdc.nal.usda.gov/food-details/90001/nutrients")
    );
    assert_eq!(food.provenance().license.as_deref(), Some("CC0-1.0"));
    assert!(food.provenance().retrieved_at.to_string().ends_with('Z'));
    assert!(food.details().raw_data.is_none());
    assert_eq!(
        food.details().extensions.as_ref().unwrap().0["usda"]["publication_date"],
        "4/1/2019"
    );
    let nutrition = food.nutrition().unwrap();
    let set = nutrition.per_100g().unwrap();
    assert_eq!(set.protein().unwrap().value(), 0.0);
    assert!(set.fat().is_none() && set.energy_kcal().is_none() && set.carbohydrates().is_none());
    assert_eq!(set.carbohydrate_by_difference().unwrap().value(), 15.2);
    assert_eq!(set.energy_atwater_general().unwrap().value(), 90.0);
    assert_eq!(set.energy_atwater_specific().unwrap().value(), 92.0);
    assert_eq!(
        set.energy_atwater_general().unwrap().kind(),
        NutrientValueKind::SourceComputed
    );
    assert_eq!(set.get("usda:1008").unwrap().value(), 91.0);
    assert_eq!(
        set.get("usda:99991").unwrap().unit().as_str(),
        "source units"
    );
    assert_eq!(
        set.get("usda:1178").unwrap().unit(),
        &Unit::INTERNATIONAL_UNIT
    );
    assert_eq!(set.get("usda:99992").unwrap().unit(), &Unit::MICROGRAM);
    let vitamin_c = set.vitamin_c().unwrap();
    assert_eq!(vitamin_c.value(), 30.0);
    assert_eq!(vitamin_c.unit(), &Unit::MILLIGRAM);
    assert_eq!(vitamin_c.qualifier(), Some(&NutrientQualifier::LessThan));
    assert_eq!(vitamin_c.kind(), NutrientValueKind::Reported);
    assert_eq!(vitamin_c.source().unwrap().index(), Some(1));
    assert_eq!(set.sugars().unwrap().value(), 2.0);
    assert_eq!(nutrition.sets()[1].sugars().unwrap().value(), 3.0);
    assert_eq!(food.servings().unwrap()[1].details().weight_g, Some(30.0));
}

#[test]
fn branded_details_keep_volume_and_label_servings_separate() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let (mut options, _) = prepared([
        response(StatusCode::OK, BRANDED),
        response(StatusCode::OK, &BRANDED.replace("MLT", "scoop")),
        response(
            StatusCode::OK,
            &BRANDED.replace("\"servingSizeUnit\": \"MLT\",", ""),
        ),
    ]);
    options.projection = FoodProjection::new(DataProfile::Full, None, None, false, true);
    let food = block_on(provider.get_by_id("90002", &options))
        .unwrap()
        .unwrap();
    assert_eq!(food.gtin().unwrap().as_str(), "00036000291452");
    assert_eq!(food.brands().unwrap(), ["Example Oats"]);
    assert_eq!(
        food.details().ingredients.as_ref().unwrap().text.as_deref(),
        Some("Water, oats")
    );
    assert!(food.details().extensions.is_none() && food.provenance().updated_at.is_none());
    let serving = &food.servings().unwrap()[0];
    assert_eq!(serving.details().weight_g, None);
    assert_eq!(serving.details().volume_ml, Some(250.0));
    let nutrition = food.nutrition().unwrap();
    assert!(nutrition.per_100g().is_none());
    let standardized = nutrition.per_100ml().unwrap();
    assert_eq!(standardized.preparation(), &PreparationState::AsSold);
    assert_eq!(standardized.energy_kcal().unwrap().value(), 30.0);
    assert_eq!(standardized.iron().unwrap().value(), 0.0);
    assert!(standardized.carbohydrate_by_difference().is_none());
    assert_eq!(standardized.get("usda:1005").unwrap().value(), 8.0);
    assert_eq!(
        standardized.sodium().unwrap().kind(),
        NutrientValueKind::SourceComputed
    );
    let label = nutrition.serving(serving.id()).unwrap();
    assert_eq!(label.energy_kcal().unwrap().value(), 75.0);
    assert!(label.iron().is_none());
    assert_eq!(label.cholesterol().unwrap().value(), 2.0);
    assert_eq!(label.get("usda:label:trans_fat").unwrap().value(), 0.0);
    assert_eq!(label.get("usda:label:carbohydrates").unwrap().value(), 20.0);
    assert_eq!(food.details().raw_data.as_ref().unwrap().as_str(), BRANDED);

    let uncertain = block_on(provider.get_by_id("90002", &options))
        .unwrap()
        .unwrap();
    let sets = uncertain.nutrition().unwrap().sets();
    assert_eq!(sets[0].amount(), Some(100.0));
    assert!(sets[0].unit().is_none());
    assert!(sets[0].calculate(20.0, Unit::GRAM).is_err());

    let partial_reference = block_on(provider.get_by_id("90002", &options))
        .unwrap()
        .unwrap();
    assert!(partial_reference.servings().is_none());
    let label = partial_reference
        .nutrition()
        .unwrap()
        .per_serving()
        .unwrap();
    assert_eq!(label.amount(), Some(250.0));
    assert!(label.unit().is_none());
    assert!(label.serving_id().is_none());
    assert_eq!(label.energy_kcal().unwrap().value(), 75.0);
}

#[test]
fn exact_barcode_checks_padding_filters_and_later_source_failures() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let page = r#"{"foods":[{"fdcId":90028,"description":"unrelated","gtinUpc":"3017620422003"},{"fdcId":90002,"description":"exact","gtinUpc":"036000291452","dataType":"Branded"},{"fdcId":90009,"description":"invalid","gtinUpc":"036000291453"}],"totalPages":3,"currentPage":1}"#;
    let repeat = page
        .replace("\"currentPage\":1", "\"currentPage\":2")
        .replace("036000291452", "00036000291452");
    let (options, fixture) = prepared([
        response(StatusCode::OK, page),
        response(StatusCode::OK, &repeat),
        response(StatusCode::SERVICE_UNAVAILABLE, "opaque failure"),
        response(
            StatusCode::OK,
            r#"{"foods":[],"currentPage":0,"totalPages":0}"#,
        ),
    ]);
    let gtin = "036000291452".parse().unwrap();
    let barcode = block_on(provider.get_by_barcode(&gtin, &options)).unwrap();
    assert_eq!(barcode.foods.len(), 1);
    assert_eq!(barcode.foods[0].identity().external_id(), "90002");
    assert_eq!(
        barcode.partial_error.unwrap().code(),
        ErrorCode::ProviderUnavailable
    );
    let empty = block_on(provider.get_by_barcode(&gtin, &options)).unwrap();
    assert!(empty.foods.is_empty() && empty.partial_error.is_none());
    let requests = fixture.requests.lock().unwrap();
    assert_eq!(requests.len(), 4);
    assert_eq!(
        body(&requests[0]),
        json!({ "query":"036000291452 0036000291452 00036000291452", "dataType":["Branded"], "pageSize":50, "pageNumber":1 })
    );
}

#[test]
fn barcode_cap_never_reports_unsearched_pages_as_not_found() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let gtin = "036000291452".parse().unwrap();
    for found in [false, true] {
        let (options, fixture) = prepared((1..=3).map(|page_number| {
            let foods = if found && page_number == 1 {
                json!([{"fdcId":90002,"description":"exact","gtinUpc":"036000291452"}])
            } else {
                json!([])
            };
            response(
                StatusCode::OK,
                &json!({"foods":foods,"totalHits":151,"currentPage":page_number}).to_string(),
            )
        }));
        let outcome = block_on(provider.get_by_barcode(&gtin, &options));
        let expected = ErrorCode::UnsupportedOperation;
        if found {
            let result = outcome.unwrap();
            assert_eq!(result.foods.len(), 1);
            assert_eq!(result.partial_error.unwrap().code(), expected);
        } else {
            assert_eq!(outcome.unwrap_err().code(), expected);
        }
        assert_eq!(fixture.requests.lock().unwrap().len(), 3);
    }
}

#[test]
fn native_batch_preserves_order_not_found_and_untrusted_entries() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let (options, fixture) = prepared([
        response(StatusCode::OK, BATCH),
        response(StatusCode::OK, "[{}]"),
        response(
            StatusCode::OK,
            r#"[{"fdcId":90004,"description":"Expected"},{"fdcId":90099,"description":"Unexpected"}]"#,
        ),
    ]);
    let ids = requested_ids(&["90005", "90004", "90007", "90004", "x", "90006"]);
    let batch = block_on(provider.get_batch(&ids, &options)).unwrap();
    assert_eq!(
        batch
            .iter()
            .map(|item| item.external_id())
            .collect::<Vec<_>>(),
        ids
    );
    assert!(
        matches!(batch[0].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Parse)
    );
    let BatchItemOutcome::Found { food } = batch[1].outcome() else {
        panic!("found survey food")
    };
    assert_eq!(
        food.nutrition()
            .unwrap()
            .per_100g()
            .unwrap()
            .protein()
            .unwrap()
            .value(),
        2.0
    );
    assert_eq!(
        food.details().categories.as_ref().unwrap(),
        &["Mixed dishes"]
    );
    assert!(matches!(batch[2].outcome(), BatchItemOutcome::NotFound));
    assert_eq!(batch[3], batch[1]);
    assert!(
        matches!(batch[4].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::InvalidRequest)
    );
    assert!(
        matches!(batch[5].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Parse)
    );
    let unattributed = block_on(provider.get_batch(&requested_ids(&["90007"]), &options)).unwrap();
    assert!(
        matches!(unattributed[0].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Parse)
    );
    let no_ids = block_on(provider.get_batch(&[], &options)).unwrap();
    assert!(no_ids.is_empty());
    let foreign =
        block_on(provider.get_batch(&requested_ids(&["90004", "90007"]), &options)).unwrap();
    assert!(matches!(
        foreign[0].outcome(),
        BatchItemOutcome::Found { .. }
    ));
    assert!(
        matches!(foreign[1].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Parse)
    );
    assert_eq!(
        block_on(provider.get_batch(&vec!["90004".into(); 21], &options))
            .unwrap_err()
            .code(),
        ErrorCode::InvalidRequest
    );
    let requests = fixture.requests.lock().unwrap();
    assert_eq!(requests.len(), 3);
    assert_eq!(requests[0].url().path(), "/fdc/v1/foods");
    assert_eq!(
        body(&requests[0]),
        json!({"fdcIds":[90005,90004,90007,90006]})
    );
}

#[test]
fn rejects_invalid_inputs_and_preserves_sanitized_upstream_errors() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let mut headers = HeaderMap::new();
    headers.insert(RETRY_AFTER, HeaderValue::from_static("12"));
    let (options, fixture) = prepared([
        Ok(HttpResponse::new(
            StatusCode::TOO_MANY_REQUESTS,
            headers,
            b"sensitive-not-a-diagnostic".to_vec(),
        )),
        response(StatusCode::OK, "{\"foods\":[null]}"),
        response(StatusCode::OK, "{\"foods\":[],\"currentPage\":99}"),
        response(StatusCode::OK, BRANDED),
        response(StatusCode::OK, "not JSON"),
    ]);
    let mut request = search_request();
    let rate = block_on(provider.search(&request, &options)).unwrap_err();
    assert_eq!(rate.code(), ErrorCode::RateLimit);
    assert_eq!(rate.details().http_status, Some(429));
    assert_eq!(rate.details().retry_after_millis, Some(12_000));
    assert!(!format!("{rate:?} {rate}").contains("sensitive-not-a-diagnostic"));
    for _ in 0..2 {
        assert_eq!(
            block_on(provider.search(&request, &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
    }
    assert_eq!(
        block_on(provider.get_by_id("90001", &options))
            .unwrap_err()
            .code(),
        ErrorCode::Parse
    );
    assert_eq!(
        block_on(provider.get_batch(&requested_ids(&["90003"]), &options))
            .unwrap_err()
            .code(),
        ErrorCode::Parse
    );

    for label in ["0", "0122", "../90002", "99999999999999999999999999"] {
        assert_eq!(
            block_on(provider.get_by_id(label, &options))
                .unwrap_err()
                .code(),
            ErrorCode::InvalidRequest
        );
    }
    request.cursor = Some(ProviderCursor::new("not a page number"));
    assert_eq!(
        block_on(provider.search(&request, &options))
            .unwrap_err()
            .code(),
        ErrorCode::InvalidRequest
    );
    request.filters.brand = Some("Fixture".into());
    assert_eq!(
        block_on(provider.search(&request, &options))
            .unwrap_err()
            .code(),
        ErrorCode::UnsupportedOperation
    );
    request.query.clear();
    assert_eq!(
        block_on(provider.search(&request, &options))
            .unwrap_err()
            .code(),
        ErrorCode::InvalidRequest
    );
    options.cancellation.cancel();
    assert_eq!(
        block_on(provider.get_by_id("90001", &options))
            .unwrap_err()
            .code(),
        ErrorCode::Cancelled
    );
    assert_eq!(
        block_on(provider.get_by_id("90001", &ProviderOptions::default()))
            .unwrap_err()
            .code(),
        ErrorCode::UnsupportedOperation
    );
    assert_eq!(fixture.requests.lock().unwrap().len(), 5);
}

#[test]
fn maps_energy_kj_legacy_atwater_manufacturer_label_nutrients_and_barcode_cancellation() {
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let payload = json!({
        "fdcId": 90010,
        "dataType": "Branded",
        "description": "Oat cereal",
        "brandOwner": "Example Holdings",
        "additionalDescriptions": "   ",
        "householdServingFullText": " ",
        "servingSize": 40,
        "servingSizeUnit": "g",
        "foodNutrients": [
            {"nutrient": {"id": 1062, "number": "268", "name": "Energy", "unitName": "kJ"}, "amount": 1500},
            {"nutrient": {"number": "957", "name": "Energy (Atwater General Factors)", "unitName": "kcal"}, "amount": 360},
            {"nutrient": {"number": "958", "name": "Energy (Atwater Specific Factors)", "unitName": "kcal"}, "amount": 355},
            {"nutrient": {"id": 1003, "unitName": "g"}, "amount": -4.0}
        ],
        "labelNutrients": {
            "calories": {"value": 150},
            "addedSugar": {"value": 3.5}
        }
    });
    let (mut options, _) = prepared([response(StatusCode::OK, &payload.to_string())]);
    options.projection = FoodProjection::new(DataProfile::Full, None, None, true, false);
    let food = block_on(provider.get_by_id("90010", &options))
        .unwrap()
        .unwrap();
    assert_eq!(food.details().manufacturer, None);
    assert_eq!(
        food.details().extensions.as_ref().unwrap().0["usda"]["brand_owner"],
        json!("Example Holdings")
    );
    assert_eq!(food.details().description, None);
    assert_eq!(food.servings().unwrap()[0].details().description, None);

    let per_100g = food.nutrition().unwrap().per_100g().unwrap();
    assert_eq!(per_100g.energy_kj().unwrap().value(), 1500.0);
    assert_eq!(per_100g.energy_atwater_general().unwrap().value(), 360.0);
    assert_eq!(per_100g.energy_atwater_specific().unwrap().value(), 355.0);
    assert!(per_100g.protein().is_none());

    let label = food.nutrition().unwrap().per_serving().unwrap();
    assert_eq!(
        label.energy_kcal().unwrap().kind(),
        NutrientValueKind::Reported
    );
    assert_eq!(label.get("usda:label:added_sugar").unwrap().value(), 3.5);

    // H-11: Cancelled on barcode page 2 must propagate Err(Cancelled) even if page 1 had a match.
    let page1 = r#"{"foods":[{"fdcId":90002,"description":"exact","gtinUpc":"036000291452","dataType":"Branded"}],"totalPages":2,"currentPage":1}"#;
    let (cancel_opts, _) = prepared([
        response(StatusCode::OK, page1),
        Err(SdkError::new(ErrorCode::Cancelled)),
    ]);
    let gtin = "036000291452".parse().unwrap();
    assert_eq!(
        block_on(provider.get_by_barcode(&gtin, &cancel_opts))
            .unwrap_err()
            .code(),
        ErrorCode::Cancelled
    );
}
