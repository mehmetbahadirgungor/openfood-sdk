#![no_main]

use std::{num::NonZeroU32, sync::Arc};

use futures::executor::block_on;
use http::{HeaderMap, StatusCode};
use libfuzzer_sys::fuzz_target;
use openfood_provider::{
    CancellationToken, FoodProvider, HttpRequest, HttpResponse, HttpTransport, ProviderOptions,
    ProviderSearchRequest, async_trait,
};
use openfood_types::{DataProfile, FoodProjection, SdkError, SearchFilters};
use openfood_usda::UsdaProvider;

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
    let provider = UsdaProvider::with_proxy("https://proxy.example/fdc/v1").unwrap();
    let options = ProviderOptions {
        projection: FoodProjection::new(DataProfile::Full, None, None, true, true),
        transport: Some(Arc::new(MemoryTransport(input.to_vec()))),
        cancellation: CancellationToken::new(),
        ..ProviderOptions::default()
    };
    let _ = block_on(provider.get_by_id("90001", &options));
    let search = ProviderSearchRequest {
        query: "oats".into(),
        page_size: NonZeroU32::new(2).unwrap(),
        cursor: None,
        filters: SearchFilters::default(),
    };
    let _ = block_on(provider.search(&search, &options));
    let batch = ["90004".to_string(), "90006".to_string()];
    let _ = block_on(provider.get_batch(&batch, &options));
});
