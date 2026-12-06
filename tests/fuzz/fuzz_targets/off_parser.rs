#![no_main]

use std::{num::NonZeroU32, sync::Arc};

use futures::executor::block_on;
use http::{HeaderMap, StatusCode};
use libfuzzer_sys::fuzz_target;
use openfood_off::OpenFoodFacts;
use openfood_provider::{
    CancellationToken, FoodProvider, HttpRequest, HttpResponse, HttpTransport, ProviderOptions,
    ProviderSearchRequest, async_trait,
};
use openfood_types::{DataProfile, ErrorCode, FoodProjection, Gtin, SdkError, SearchFilters};

struct MemoryTransport(Vec<u8>);

#[async_trait]
impl HttpTransport for MemoryTransport {
    async fn send(
        &self,
        _request: HttpRequest,
        _cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        Ok(HttpResponse::new(
            StatusCode::OK,
            HeaderMap::new(),
            self.0.clone(),
        ))
    }
}

fuzz_target!(|input: &[u8]| {
    let provider =
        OpenFoodFacts::new(
            "OpenFood Fuzz/0.1 (https://github.com/mehmetbahadirgungor/openfood-sdk)",
        )
            .unwrap();
    let options = ProviderOptions {
        projection: FoodProjection::new(DataProfile::Full, None, None, true, true),
        language: Some("en".into()),
        country: Some("us".into()),
        transport: Some(Arc::new(MemoryTransport(input.to_vec()))),
        cancellation: CancellationToken::new(),
        ..ProviderOptions::default()
    };
    let gtin = Gtin::parse("0036000291452").unwrap();
    let _ = block_on(provider.get_by_barcode(&gtin, &options));
    let search = ProviderSearchRequest {
        query: "oat".into(),
        page_size: NonZeroU32::new(4).unwrap(),
        cursor: None,
        filters: SearchFilters::default(),
    };
    let res = block_on(provider.search(&search, &options));
    if let Err(err) = res {
        assert_ne!(err.code(), ErrorCode::ClientClosed);
    }
});
