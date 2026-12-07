#![cfg(not(target_arch = "wasm32"))]

use std::{
    collections::VecDeque,
    num::NonZeroU32,
    sync::{Arc, Mutex},
};

use futures::executor::block_on;
use http::{HeaderMap, HeaderValue, Method, StatusCode, header};
use openfood_off::OpenFoodFacts;
use openfood_provider::{
    BatchSupport, CancellationToken, FoodProvider, HttpRequest, HttpResponse, HttpTransport,
    ProviderCursor, ProviderOptions, ProviderSearchRequest, async_trait,
};
use openfood_types::{
    DataProfile, ErrorCode, FoodProjection, NutrientQualifier, NutrientValueKind, NutritionBasis,
    PreparationState, SdkError, SearchFilters, Timestamp, Unit,
};
use serde_json::{Value, json};

const PRODUCT: &str = include_str!("../../../../tests/fixtures/off/product.json");
const SEARCH: &str = include_str!("../../../../tests/fixtures/off/search.json");
const LEGACY: &str = include_str!("../../../../tests/fixtures/off/legacy.json");
const AGENT: &str = "OpenFoodFixture/0.1 (test@example.invalid)";

struct FixtureTransport {
    responses: Mutex<VecDeque<Result<HttpResponse, SdkError>>>,
    requests: Mutex<Vec<HttpRequest>>,
}

#[async_trait]
impl HttpTransport for FixtureTransport {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        assert!(!cancellation.is_cancelled());
        self.requests.lock().unwrap().push(request);
        self.responses
            .lock()
            .unwrap()
            .pop_front()
            .expect("unexpected provider request")
    }
}

fn response(code: StatusCode, body: &str) -> Result<HttpResponse, SdkError> {
    Ok(HttpResponse::new(
        code,
        HeaderMap::new(),
        body.as_bytes().to_vec(),
    ))
}

fn fixture(
    responses: impl IntoIterator<Item = Result<HttpResponse, SdkError>>,
    projection: FoodProjection,
) -> (Arc<FixtureTransport>, ProviderOptions) {
    let transport = Arc::new(FixtureTransport {
        responses: Mutex::new(responses.into_iter().collect()),
        requests: Mutex::new(Vec::new()),
    });
    let options = ProviderOptions {
        transport: Some(transport.clone()),
        projection,
        ..ProviderOptions::default()
    };
    (transport, options)
}

fn projection(profile: DataProfile) -> FoodProjection {
    FoodProjection::new(profile, None, None, false, false)
}

fn request() -> ProviderSearchRequest {
    ProviderSearchRequest {
        query: "oat (drink)".to_owned(),
        page_size: NonZeroU32::new(20).unwrap(),
        cursor: None,
        filters: SearchFilters::default(),
    }
}

fn provider() -> OpenFoodFacts {
    OpenFoodFacts::new(AGENT).unwrap()
}

#[test]
fn configures_identified_secure_endpoints_and_distinct_quotas() {
    let provider = provider();
    assert_eq!(provider.id(), "off");
    let capabilities = provider.capabilities();
    assert!(capabilities.text_search && capabilities.barcode_lookup && capabilities.id_lookup);
    assert_eq!(capabilities.max_page_size.unwrap().get(), 20);
    assert_eq!(capabilities.batch_support(), BatchSupport::SdkEmulated);
    assert!(capabilities.upstream_field_selection && capabilities.filters.country);
    assert!(capabilities.restrictions.allow_caching && capabilities.restrictions.allow_raw_data);
    assert!(provider.limits().shared_http);
    assert_eq!(
        provider.limits().endpoint_quotas["product"]
            .max_attempts
            .get(),
        15
    );
    assert_eq!(
        provider.limits().endpoint_quotas["search"]
            .max_attempts
            .get(),
        10
    );
    for url in [
        "http://example.invalid",
        "https://secret@example.invalid",
        "https://example.invalid/?key=secret",
        "https://example.invalid/#secret",
        "not a URL",
    ] {
        assert!(OpenFoodFacts::with_endpoints(AGENT, url, "https://example.invalid").is_err());
    }
    for user_agent in ["", " ", "App\nAgent"] {
        assert!(OpenFoodFacts::new(user_agent).is_err());
    }
}

#[test]
fn maps_product_detail_with_alternative_sources_and_preserves_original_raw() {
    let projected = FoodProjection::new(DataProfile::Full, None, None, true, true);
    let (transport, options) = fixture([response(StatusCode::OK, PRODUCT)], projected);
    let food = block_on(provider().get_by_id("0036000291452", &options))
        .unwrap()
        .unwrap();
    assert_eq!(food.name(), "Fixture oat drink");
    assert_eq!(food.identity().external_id(), "0036000291452");
    assert_eq!(food.gtin().unwrap().as_str(), "00036000291452");
    assert_eq!(food.brands().unwrap(), ["Fixture Brand", "Example Foods"]);
    let provenance = food.provenance();
    assert_eq!(provenance.license.as_deref(), Some("ODbL-1.0"));
    assert_eq!(
        provenance.source_url.as_deref(),
        Some("https://world.openfoodfacts.org/product/0036000291452")
    );
    assert_eq!(
        provenance.updated_at,
        Some(Timestamp::from_second(1763123456).unwrap())
    );

    let nutrition = food.nutrition().unwrap();
    assert_eq!(nutrition.sets().len(), 6);
    let recommended = nutrition.per_100g().unwrap();
    assert!(recommended.is_provider_recommended());
    let protein = recommended.protein().unwrap();
    assert_eq!(protein.value(), 0.0);
    assert_eq!(protein.kind(), NutrientValueKind::SourceComputed);
    assert_eq!(protein.qualifier(), Some(&NutrientQualifier::LessThan));
    let source = protein.source().unwrap();
    assert_eq!(source.name(), Some("packaging"));
    assert_eq!(source.index(), Some(0));
    assert_eq!(source.reference(), Some("100ml"));
    assert_eq!(recommended.vitamin_c().unwrap().value(), 30.0);
    assert_eq!(recommended.vitamin_c().unwrap().unit(), &Unit::MILLIGRAM);
    assert_eq!(recommended.calcium().unwrap().value(), 120.0);
    assert_eq!(recommended.iron().unwrap().value(), 2.0);
    assert_eq!(recommended.energy_kcal().unwrap().value(), 41.0);
    assert_eq!(
        nutrition.sets()[1].energy_kcal().unwrap().kind(),
        NutrientValueKind::SourceComputed
    );
    assert_eq!(nutrition.sets()[1].energy_kcal().unwrap().value(), 40.0);
    assert_eq!(
        recommended.get("off:alcohol").unwrap().unit().as_str(),
        "% vol"
    );
    assert_eq!(recommended.get("off:unmapped").unwrap().value(), 0.0);
    assert!(recommended.get("off:missing").is_none());
    assert!(recommended.get("off:no-unit").is_none());

    let volume = nutrition.per_100ml().unwrap();
    assert_eq!(volume.sugars().unwrap().value(), 4.0);
    assert_eq!(volume.sodium().unwrap().value(), 40.0);
    assert_eq!(
        volume.sodium().unwrap().kind(),
        NutrientValueKind::SourceComputed
    );
    let servings = food.servings().unwrap();
    assert_eq!(servings.len(), 2);
    assert_eq!(servings[0].details().volume_ml, Some(330.0));
    assert_eq!(servings[0].details().weight_g, None);
    assert_eq!(
        nutrition
            .serving(servings[0].id())
            .unwrap()
            .sugars()
            .unwrap()
            .value(),
        11.0
    );
    assert_eq!(servings[1].details().weight_g, Some(20.0));
    let prepared = nutrition.serving(servings[1].id()).unwrap();
    assert_eq!(prepared.preparation(), &PreparationState::Prepared);
    assert_eq!(prepared.fat().unwrap().kind(), NutrientValueKind::Estimated);
    let uncertain = &nutrition.sets()[5];
    assert_eq!(uncertain.basis(), NutritionBasis::Custom);
    assert_eq!(uncertain.amount(), None);
    assert_eq!(uncertain.unit(), None);
    assert_eq!(
        uncertain.get("off:x-compound").unwrap().unit().as_str(),
        "provider:fl oz"
    );
    assert_eq!(
        uncertain.source().unwrap().reference(),
        Some("declared packet")
    );
    assert!(uncertain.calculate(100.0, Unit::GRAM).is_err());

    let details = food.details();
    assert_eq!(
        details
            .allergens
            .as_ref()
            .unwrap()
            .traces
            .as_deref()
            .unwrap(),
        ["en:milk"]
    );
    assert_eq!(
        details
            .ingredients
            .as_ref()
            .unwrap()
            .items
            .as_deref()
            .unwrap(),
        ["Water", "oats"]
    );
    assert_eq!(
        details.packaging.as_ref().unwrap()[0].shape.as_deref(),
        Some("en:carton")
    );
    let media = details.media.as_deref().unwrap();
    assert_eq!(media.len(), 2);
    assert_eq!(media[0].license.as_deref(), Some("CC-BY-SA"));
    let nutrition_image = media
        .iter()
        .find(|image| image.role.as_deref() == Some("nutrition"))
        .unwrap();
    assert_eq!(nutrition_image.language.as_deref(), Some("fr"));
    assert!(nutrition_image.url.ends_with("/nutrition.400.jpg"));
    assert_eq!(
        details.localization.as_ref().unwrap().variants["fr"]
            .name
            .as_deref(),
        Some("Boisson d’avoine exemple")
    );
    assert!(details.extensions.as_ref().unwrap().0["off"].contains_key("tags_sources"));
    assert_eq!(details.raw_data.as_ref().unwrap().as_str(), PRODUCT);

    let requests = transport.requests.lock().unwrap();
    assert_eq!(requests.len(), 1);
    assert_eq!(requests[0].url().path(), "/api/v3.6/product/0036000291452");
    assert_eq!(requests[0].quota_scope(), Some("product"));
    assert_eq!(requests[0].headers()[header::USER_AGENT], AGENT);
    assert!(
        !requests[0]
            .url()
            .query_pairs()
            .any(|(name, _)| name == "fields")
    );
}

#[test]
fn limits_basic_product_requests_and_verifies_barcode_identity() {
    let (transport, options) = fixture(
        [
            response(StatusCode::OK, PRODUCT),
            response(StatusCode::OK, PRODUCT),
            response(StatusCode::NOT_FOUND, ""),
        ],
        projection(DataProfile::Basic),
    );
    let gtin = "036000291452".parse().unwrap();
    let result = block_on(provider().get_by_barcode(&gtin, &options)).unwrap();
    assert_eq!(result.foods[0].gtin(), Some(&gtin));
    assert!(result.foods[0].nutrition().is_none());
    assert!(result.foods[0].details().raw_data.is_none());
    let other = "96385074".parse().unwrap();
    assert_eq!(
        block_on(provider().get_by_barcode(&other, &options))
            .unwrap_err()
            .code(),
        ErrorCode::Parse
    );
    assert!(
        block_on(provider().get_by_id("unknown", &options))
            .unwrap()
            .is_none()
    );
    let requests = transport.requests.lock().unwrap();
    assert_eq!(requests[0].url().path(), "/api/v3.6/product/00036000291452");
    let fields = requests[0]
        .url()
        .query_pairs()
        .find_map(|(key, value)| (key == "fields").then_some(value))
        .unwrap();
    assert!(fields.contains("brands"));
    assert!(!fields.contains("nutrition"));
}

#[test]
fn preserves_legacy_uncertainty_and_internal_codes() {
    let (_, options) = fixture(
        [response(StatusCode::OK, LEGACY)],
        projection(DataProfile::Nutrition),
    );
    let food = block_on(provider().get_by_id("2000000000008", &options))
        .unwrap()
        .unwrap();
    assert_eq!(food.gtin(), None);
    let sets = food.nutrition().unwrap().sets();
    assert_eq!(sets.len(), 2);
    assert_eq!(sets[0].amount(), Some(100.0));
    assert_eq!(sets[0].unit(), None);
    assert_eq!(sets[0].fat().unwrap().value(), 0.0);
    assert!(sets[0].sodium().is_none());
    assert_eq!(sets[0].salt().unwrap().value(), 0.2);
    assert_eq!(
        sets[0].vitamin_c().unwrap().qualifier(),
        Some(&NutrientQualifier::LessThanOrEqual)
    );
    assert_eq!(sets[0].get("off:unknown").unwrap().value(), 2.0);
    assert_eq!(sets[1].preparation(), &PreparationState::Prepared);
    assert_eq!(sets[1].serving_id(), None);
    assert_eq!(food.servings().unwrap()[0].details().volume_ml, Some(210.0));
}

#[test]
fn posts_filtered_paginated_search_and_uses_indexed_product_fields() {
    let second =
        r#"{"page":2,"page_count":2,"count":5,"is_count_exact":false,"timed_out":true,"hits":[]}"#;
    let (transport, mut options) = fixture(
        [
            response(StatusCode::OK, SEARCH),
            response(StatusCode::OK, second),
        ],
        projection(DataProfile::Product),
    );
    options.language = Some("EN-US".to_owned());
    options.fallback_languages = vec!["FR".to_owned(), "unknown".to_owned()];
    let mut request = request();
    request.filters.brand = Some(r#"brand" trial"#.to_owned());
    request.filters.category = Some("en:oat-milks".to_owned());
    request.filters.country = Some("en:france".to_owned());
    let provider = OpenFoodFacts::with_endpoints(
        AGENT,
        "https://product.invalid",
        "https://search.invalid/prefix/",
    )
    .unwrap();
    let first = block_on(provider.search(&request, &options)).unwrap();
    assert_eq!(first.foods.len(), 2);
    assert_eq!(first.foods[0].name(), "Indexed fixture");
    assert_eq!(first.foods[0].brands().unwrap(), ["xx:fixture-brand"]);
    assert_eq!(first.foods[0].details().media.as_ref().unwrap().len(), 1);
    assert_eq!(first.total_count, Some(5));
    request.cursor = first.next_cursor;
    assert_eq!(request.cursor.as_ref().unwrap().as_str(), "2");
    let problem = block_on(provider.search(&request, &options)).unwrap_err();
    assert_eq!(problem.code(), ErrorCode::Timeout);
    let requests = transport.requests.lock().unwrap();
    assert_eq!(requests.len(), 2);
    assert_eq!(requests[0].method(), Method::POST);
    assert_eq!(requests[0].url().path(), "/prefix/search");
    assert_eq!(requests[0].url().host_str(), Some("search.invalid"));
    assert_eq!(requests[0].quota_scope(), Some("search"));
    assert!(requests[0].is_retry_safe());
    let body: Value = serde_json::from_slice(requests[0].body().unwrap()).unwrap();
    assert_eq!(
        body["q"],
        r#"brands:"brand\" trial" categories:"en:oat-milks" countries:"en:france" oat \(drink\)"#
    );
    assert_eq!(body["langs"], json!(["en", "fr"]));
    assert_eq!(body["page_size"], 20);
    assert!(
        body["fields"]
            .as_array()
            .unwrap()
            .contains(&json!("image_front_url"))
    );
}

#[test]
fn bounded_enrichment_keeps_indexed_hits_when_detail_fails() {
    let limited = Ok(HttpResponse::new(
        StatusCode::TOO_MANY_REQUESTS,
        HeaderMap::from_iter([(header::RETRY_AFTER, HeaderValue::from_static("9"))]),
        Vec::new(),
    ));
    let (transport, mut options) = fixture(
        [
            response(StatusCode::OK, SEARCH),
            response(StatusCode::OK, PRODUCT),
            limited,
        ],
        projection(DataProfile::Nutrition),
    );
    options.country = Some("FR".to_owned());
    let page = block_on(provider().search(&request(), &options)).unwrap();
    assert_eq!(page.foods.len(), 2);
    assert_eq!(page.foods[0].name(), "Fixture oat drink");
    assert!(page.foods[0].nutrition().is_some());
    assert_eq!(page.foods[1].name(), "Second fixture");
    assert!(page.foods[1].nutrition().is_none());
    let error = page.partial_error.unwrap();
    assert_eq!(error.code(), ErrorCode::RateLimit);
    assert_eq!(error.details().retry_after_millis, Some(9000));
    let requests = transport.requests.lock().unwrap();
    assert_eq!(requests.len(), 3);
    let body: Value = serde_json::from_slice(requests[0].body().unwrap()).unwrap();
    assert_eq!(body["page_size"], 4);
    assert!(!body["q"].as_str().unwrap().contains("countries:"));
    assert_eq!(requests[1].quota_scope(), Some("product"));
    assert!(
        requests[1]
            .url()
            .query_pairs()
            .any(|(key, value)| key == "cc" && value == "fr")
    );
}

#[test]
fn handles_invalid_missing_cancelled_and_malformed_sources() {
    let (transport, options) = fixture(
        [
            response(
                StatusCode::OK,
                r#"{"status":"failure","result":{"id":"product_not_found"}}"#,
            ),
            response(StatusCode::OK, r#"{"status":"failure"}"#),
            response(StatusCode::OK, "{}"),
            response(StatusCode::OK, "malformed"),
            response(StatusCode::SERVICE_UNAVAILABLE, "{}"),
            response(StatusCode::OK, PRODUCT),
            response(StatusCode::OK, r#"{"page":8,"page_count":8,"hits":[]}"#),
        ],
        projection(DataProfile::Basic),
    );
    let provider = provider();
    assert!(
        block_on(provider.get_by_id("missing", &options))
            .unwrap()
            .is_none()
    );
    for body_error in [
        ErrorCode::Parse,
        ErrorCode::Parse,
        ErrorCode::Parse,
        ErrorCode::ProviderUnavailable,
    ] {
        let error = block_on(provider.get_by_id("example", &options)).unwrap_err();
        assert_eq!(error.code(), body_error);
    }
    assert_eq!(
        block_on(provider.get_by_id("wrong", &options))
            .unwrap_err()
            .code(),
        ErrorCode::Parse
    );
    assert_eq!(
        block_on(provider.search(&request(), &options))
            .unwrap_err()
            .code(),
        ErrorCode::Parse
    );
    for invalid in ["", "..", "a/b", "a?b", "a\n"] {
        assert_eq!(
            block_on(provider.get_by_id(invalid, &options))
                .unwrap_err()
                .code(),
            ErrorCode::InvalidRequest
        );
    }
    let mut request = request();
    request.cursor = Some(ProviderCursor::new("0"));
    assert_eq!(
        block_on(provider.search(&request, &options))
            .unwrap_err()
            .code(),
        ErrorCode::InvalidRequest
    );
    request.cursor = None;
    request.query.clear();
    assert_eq!(
        block_on(provider.search(&request, &options))
            .unwrap_err()
            .code(),
        ErrorCode::InvalidRequest
    );
    request.query = "test".into();
    request.filters.brand = Some("\n".into());
    assert_eq!(
        block_on(provider.search(&request, &options))
            .unwrap_err()
            .code(),
        ErrorCode::InvalidRequest
    );
    options.cancellation.cancel();
    assert_eq!(
        block_on(provider.get_by_id("valid", &options))
            .unwrap_err()
            .code(),
        ErrorCode::Cancelled
    );
    assert_eq!(transport.requests.lock().unwrap().len(), 7);
    let error = block_on(provider.get_by_id("valid", &ProviderOptions::default())).unwrap_err();
    assert_eq!(error.code(), ErrorCode::UnsupportedOperation);
}

#[test]
fn normalizes_units_localization_fallbacks_legacy_sets_and_basic_search() {
    // H-10: Basic search with an unparseable hit never makes unsolicited detail calls or fabricates RateLimit.
    let (transport, options) = fixture(
        [response(
            StatusCode::OK,
            r#"{"page":1,"page_count":1,"hits":[{"code":"bad-hit"},{"code":"ok-hit","product_name":"Oats","product_name_FR":"Avoine"}]}"#,
        )],
        projection(DataProfile::Basic),
    );
    let page = block_on(provider().search(&request(), &options)).unwrap();
    assert_eq!(page.foods.len(), 1);
    assert_eq!(page.partial_error.unwrap().code(), ErrorCode::Parse);
    assert_eq!(transport.requests.lock().unwrap().len(), 1);

    // H-10 + L-05: Fallback variant updates localization.language, lowercases variant keys,
    // ignores "best" in display images, and escapes < > AND/OR/NOT.
    let mut query_req = request();
    query_req.query = "milk AND oats <raw>".into();
    let (search_transport, mut search_opts) = fixture(
        [response(
            StatusCode::OK,
            r#"{"page":1,"page_count":1,"hits":[{"code":"02000000000008","product_name":{"fr":"Avoine"},"product_name_FR":"Avoine","lc":"en"}]}"#,
        )],
        projection(DataProfile::Basic).with_field(openfood_types::FoodField::Localization),
    );
    search_opts.language = Some("fr".into());
    let search_page = block_on(provider().search(&query_req, &search_opts)).unwrap();
    let hit = &search_page.foods[0];
    assert_eq!(hit.gtin(), None);
    assert_eq!(hit.name(), "Avoine");
    assert_eq!(
        hit.details()
            .localization
            .as_ref()
            .unwrap()
            .language
            .as_deref(),
        Some("fr")
    );
    assert!(
        hit.details()
            .localization
            .as_ref()
            .unwrap()
            .variants
            .contains_key("fr")
    );
    let body: Value =
        serde_json::from_slice(search_transport.requests.lock().unwrap()[0].body().unwrap())
            .unwrap();
    assert_eq!(body["q"], r#"milk "AND" oats \<raw\>"#);

    let (_detail_transport, mut detail_opts) = fixture(
        [response(
            StatusCode::OK,
            r#"{"status":"success","product":{"code":"0036000291452","product_name":"Drink","selected_images":{"front":{"display":{"best":"https://images.openfoodfacts.org/best.jpg"}}},"nutrition":{"aggregated_set":{"per":"100g","nutrients":{"energy-kj":{"value":171,"unit":" kj "},"proteins":{"value":-2,"unit":"G"},"calcium":{"value":1e308,"unit":"kg"}}}}}}"#,
        )],
        projection(DataProfile::Full),
    );
    detail_opts.language = Some("fr".into());
    let detail = block_on(provider().get_by_id("0036000291452", &detail_opts))
        .unwrap()
        .unwrap();
    assert_eq!(detail.details().media.as_ref().unwrap()[0].language, None);
    let per_100g = detail.nutrition().unwrap().per_100g().unwrap();
    assert_eq!(per_100g.energy_kj().unwrap().value(), 171.0);
    assert_eq!(per_100g.energy_kj().unwrap().unit(), &Unit::KILOJOULE);
    assert!(per_100g.protein().is_none());
    assert!(per_100g.calcium().is_none());
    assert_eq!(per_100g.get("off:calcium").unwrap().unit(), &Unit::KILOGRAM);

    // M-11: Legacy 100g retains gram reference when product_quantity_unit is omitted and skips bad keys;
    // 0200... barcode short-circuits cleanly.
    let legacy_no_qty_unit = r#"{"status":"success","product":{"code":"0036000291452","product_name":"Legacy","nutrition_data_per":"100g","nutriments":{"bad:key_value":1,"bad:key_unit":"g","energy-kj_value":200,"energy-kj_unit":"kj"}}}"#;
    let (transport2, nut_opts) = fixture(
        [response(StatusCode::OK, legacy_no_qty_unit)],
        projection(DataProfile::Nutrition),
    );
    let legacy_food = block_on(provider().get_by_id("0036000291452", &nut_opts))
        .unwrap()
        .unwrap();
    let per_100g = legacy_food.nutrition().unwrap().per_100g().unwrap();
    assert_eq!(per_100g.energy_kj().unwrap().value(), 200.0);
    let internal_gtin: openfood_types::Gtin = "02000000000008".parse().unwrap();
    let internal_res = block_on(provider().get_by_barcode(&internal_gtin, &nut_opts)).unwrap();
    assert!(internal_res.foods.is_empty());
    assert_eq!(transport2.requests.lock().unwrap().len(), 1);

    // FR-038 / FR-041: Relabeling a record to a fallback variant must not inherit primary-language
    // untagged description/ingredients_text/ingredients items into the relabeled language.
    let mixed_payload = r#"{
        "status":"success",
        "product":{
            "code":"0036000291452",
            "lang":"en",
            "product_name_fr":"Lait d'avoine",
            "generic_name":"Dairy alternative",
            "ingredients_text":"Water, oats",
            "ingredients":[{"text":"Water"},{"text":"Oats"}]
        }
    }"#;
    let (_mixed_tx, mut fr_opts) = fixture(
        [response(StatusCode::OK, mixed_payload)],
        projection(DataProfile::Full),
    );
    fr_opts.language = Some("fr".into());
    fr_opts.language_fallback = openfood_types::LanguageFallback::None;
    let fr_food = block_on(provider().get_by_id("0036000291452", &fr_opts))
        .unwrap()
        .unwrap();
    assert_eq!(fr_food.name(), "Lait d'avoine");
    assert_eq!(
        fr_food
            .details()
            .localization
            .as_ref()
            .unwrap()
            .language
            .as_deref(),
        Some("fr")
    );
    assert_eq!(fr_food.details().description, None);
    assert_eq!(fr_food.details().ingredients, None);
    let en_variant = &fr_food.details().localization.as_ref().unwrap().variants["en"];
    assert_eq!(en_variant.ingredients_text.as_deref(), Some("Water, oats"));

    let fr_with_fr_ing = r#"{
        "status":"success",
        "product":{
            "code":"0036000291452",
            "lang":"en",
            "product_name_fr":"Lait d'avoine",
            "ingredients_text":"Water, oats",
            "ingredients_text_fr":"Eau, avoine"
        }
    }"#;
    let (_fr_tx, mut fr_opts2) = fixture(
        [response(StatusCode::OK, fr_with_fr_ing)],
        projection(DataProfile::Full),
    );
    fr_opts2.language = Some("fr".into());
    fr_opts2.language_fallback = openfood_types::LanguageFallback::None;
    let fr_food_with_ing = block_on(provider().get_by_id("0036000291452", &fr_opts2))
        .unwrap()
        .unwrap();
    assert_eq!(
        fr_food_with_ing
            .details()
            .ingredients
            .as_ref()
            .and_then(|i| i.text.as_deref()),
        Some("Eau, avoine")
    );
}
