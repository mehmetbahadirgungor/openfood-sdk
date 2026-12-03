use openfood_provider::{
    FoodProvider, ProviderCapabilities, ProviderOptions, ProviderRef, async_trait,
};
use openfood_types::{ErrorCode, Food, SdkError};

#[cfg(not(target_arch = "wasm32"))]
mod native {
    use std::{num::NonZeroU32, sync::Arc};

    use futures::executor::block_on;
    use openfood_provider::{
        BatchSupport, FilterCapabilities, ProviderBarcodeResult, ProviderCursor,
        ProviderSearchPage, ProviderSearchRequest,
    };
    use openfood_types::{FoodDetails, FoodIdentity, Gtin, Provenance, SearchFilters, Timestamp};

    use super::*;

    struct DisabledOperations;

    #[async_trait]
    impl FoodProvider for DisabledOperations {
        fn id(&self) -> &str {
            "disabled"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities::default()
        }
    }

    struct FixtureProvider(Food);

    #[async_trait]
    impl FoodProvider for FixtureProvider {
        fn id(&self) -> &str {
            "fixture"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                text_search: true,
                barcode_lookup: true,
                id_lookup: true,
                pagination: true,
                max_page_size: NonZeroU32::new(2),
                filters: FilterCapabilities {
                    brand: true,
                    ..FilterCapabilities::default()
                },
                ..ProviderCapabilities::default()
            }
        }

        async fn get_by_barcode(
            &self,
            gtin: &Gtin,
            _options: &ProviderOptions,
        ) -> Result<ProviderBarcodeResult, SdkError> {
            if self.0.gtin() != Some(gtin) {
                return Ok(ProviderBarcodeResult::default());
            }
            Ok(ProviderBarcodeResult {
                foods: vec![self.0.clone()],
                partial_error: Some(SdkError::new(ErrorCode::Timeout)),
            })
        }

        async fn search(
            &self,
            request: &ProviderSearchRequest,
            options: &ProviderOptions,
        ) -> Result<ProviderSearchPage, SdkError> {
            if options.cancellation.is_cancelled() {
                return Err(SdkError::new(ErrorCode::Cancelled));
            }
            assert_eq!(request.query, "oats");
            assert_eq!(request.page_size.get(), 1);
            if request.cursor.is_some() {
                assert_eq!(
                    request.cursor.as_ref().map(ProviderCursor::as_str),
                    Some("next-fixture-page")
                );
                return Ok(ProviderSearchPage::default());
            }
            Ok(ProviderSearchPage {
                foods: vec![self.0.clone()],
                total_count: Some(1),
                next_cursor: Some(ProviderCursor::new("next-fixture-page")),
                partial_error: Some(SdkError::new(ErrorCode::Timeout)),
            })
        }

        async fn get_by_id(
            &self,
            id: &str,
            options: &ProviderOptions,
        ) -> Result<Option<Food>, SdkError> {
            if id == "cancellable" {
                options.cancellation.cancelled().await;
                return Err(SdkError::new(ErrorCode::Cancelled));
            }
            Ok((id == self.0.identity().external_id()).then(|| self.0.clone()))
        }
    }

    fn fixture_provider() -> ProviderRef {
        Arc::new(FixtureProvider(
            Food::new(
                FoodIdentity::new("fixture", "001", Some("036000291452".parse().unwrap())).unwrap(),
                "Oats",
                Provenance::new(Timestamp::UNIX_EPOCH),
                FoodDetails::default(),
            )
            .unwrap(),
        ))
    }

    fn search_request() -> ProviderSearchRequest {
        ProviderSearchRequest {
            query: "oats".into(),
            page_size: NonZeroU32::MIN,
            cursor: None,
            filters: SearchFilters {
                brand: Some("Example".into()),
                ..SearchFilters::default()
            },
        }
    }

    #[test]
    fn optional_operations_return_the_same_unsupported_error() {
        let provider: ProviderRef = Arc::new(DisabledOperations);
        let options = ProviderOptions::default();
        let gtin = "036000291452".parse().unwrap();
        let error = SdkError::new(ErrorCode::UnsupportedOperation);
        assert_eq!(provider.id(), "disabled");
        assert_eq!(
            provider.capabilities().batch_support(),
            BatchSupport::Unsupported
        );
        assert_eq!(
            block_on(provider.search(&search_request(), &options)),
            Err(error)
        );
        assert_eq!(
            block_on(provider.get_by_barcode(&gtin, &options)),
            Err(error)
        );
        assert_eq!(block_on(provider.get_by_id("1", &options)), Err(error));
        assert_eq!(
            block_on(provider.get_batch(&["1".into()], &options)),
            Err(error)
        );
    }

    #[test]
    fn native_provider_objects_support_custom_async_retrieval() {
        fn assert_send_sync<T: Send + Sync>(_: &T) {}
        fn require_send<T: Send>(value: T) -> T {
            value
        }

        let provider = fixture_provider();
        assert_send_sync(&provider);
        let options = ProviderOptions::default();
        let mut request = search_request();
        let mut capabilities = provider.capabilities();
        assert_eq!(capabilities.max_page_size, NonZeroU32::new(2));
        assert!(capabilities.filters.supports(&request.filters));
        for filters in [
            SearchFilters {
                category: Some("Cereal".into()),
                ..SearchFilters::default()
            },
            SearchFilters {
                country: Some("TR".into()),
                ..SearchFilters::default()
            },
        ] {
            assert!(!capabilities.filters.supports(&filters));
        }
        assert!(!FilterCapabilities::default().supports(&request.filters));
        assert_eq!(capabilities.batch_support(), BatchSupport::SdkEmulated);
        capabilities.batch_lookup = true;
        assert_eq!(capabilities.batch_support(), BatchSupport::Native);

        let first = block_on(require_send(provider.search(&request, &options))).unwrap();
        assert_eq!(first.foods[0].identity().provider_id(), provider.id());
        assert_eq!(first.total_count, Some(1));
        assert_eq!(first.partial_error, Some(SdkError::new(ErrorCode::Timeout)));
        let barcode =
            block_on(provider.get_by_barcode(first.foods[0].gtin().unwrap(), &options)).unwrap();
        assert_eq!(barcode.foods, first.foods);
        assert_eq!(
            barcode.partial_error,
            Some(SdkError::new(ErrorCode::Timeout))
        );
        let cursor = first.next_cursor.unwrap();
        assert_eq!(format!("{cursor:?}"), "ProviderCursor(<redacted>)");
        request.cursor = Some(cursor);
        assert_eq!(
            block_on(provider.search(&request, &options)),
            Ok(ProviderSearchPage::default())
        );
        assert_eq!(
            block_on(provider.get_by_id("001", &options)).unwrap(),
            first.foods.into_iter().next()
        );
        assert_eq!(block_on(provider.get_by_id("002", &options)), Ok(None));
    }

    #[test]
    fn cancellation_releases_a_waiting_provider_future() {
        let provider = fixture_provider();
        let options = ProviderOptions::default();
        let active = provider.get_by_id("cancellable", &options);
        block_on(async {
            let mut active = active;
            assert!(futures::poll!(&mut active).is_pending());
            options.clone().cancellation.cancel();
            assert_eq!(active.await, Err(SdkError::new(ErrorCode::Cancelled)));
            assert_eq!(
                provider.search(&search_request(), &options).await,
                Err(SdkError::new(ErrorCode::Cancelled)),
            );
        });
    }
}

#[cfg(target_arch = "wasm32")]
mod browser {
    use std::{cell::Cell, rc::Rc};

    use super::*;

    struct LocalProvider(Rc<Cell<u32>>);

    #[async_trait(?Send)]
    impl FoodProvider for LocalProvider {
        fn id(&self) -> &str {
            "browser-local"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                ..ProviderCapabilities::default()
            }
        }

        async fn get_by_id(
            &self,
            _id: &str,
            options: &ProviderOptions,
        ) -> Result<Option<Food>, SdkError> {
            let calls = Rc::clone(&self.0);
            options.cancellation.cancelled().await;
            calls.set(calls.get() + 1);
            Err(SdkError::new(ErrorCode::Cancelled))
        }
    }

    #[test]
    fn provider_objects_allow_non_send_state_and_futures() {
        let local: ProviderRef = Rc::new(LocalProvider(Rc::new(Cell::new(0))));
        let options = ProviderOptions::default();
        assert_eq!(local.id(), "browser-local");
        assert!(local.capabilities().id_lookup);
        let pending = local.get_by_id("001", &options);
        options.cancellation.cancel();
        // Compile-check local trait dispatch without depending on a browser event loop in this test.
        drop(pending);
    }
}
