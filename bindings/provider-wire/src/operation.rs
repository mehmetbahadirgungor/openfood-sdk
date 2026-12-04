//! Provider request and reply packets shared by independently built adapters.

use std::num::NonZeroU32;

use openfood_provider::{
    CancellationToken, FoodProvider, HttpTransportRef, ProviderCursor, ProviderOptions,
    ProviderSearchRequest,
};
use openfood_types::{
    BatchItem, ErrorCode, Food, FoodProjection, Gtin, LanguageFallback, SdkError, SearchFilters,
};
use serde::{Deserialize, Serialize};

use crate::PacketVersion;

/// A resolved request. Limits and provider routing are applied by the caller.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
pub enum ProviderCall {
    Search {
        query: String,
        page_size: NonZeroU32,
        cursor: Option<String>,
        filters: SearchFilters,
    },
    Barcode {
        gtin: Gtin,
    },
    Id {
        external_id: String,
    },
    Batch {
        external_ids: Vec<String>,
    },
}

/// Resolved settings transferable across the provider boundary. The callee
/// supplies the cancellation and transport handles locally for each attempt.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CallOptions {
    pub projection: FoodProjection,
    pub language: Option<String>,
    pub country: Option<String>,
    pub language_fallback: LanguageFallback,
    pub fallback_languages: Vec<String>,
}

impl From<&ProviderOptions> for CallOptions {
    fn from(options: &ProviderOptions) -> Self {
        Self {
            projection: options.projection.clone(),
            language: options.language.clone(),
            country: options.country.clone(),
            language_fallback: options.language_fallback,
            fallback_languages: options.fallback_languages.clone(),
        }
    }
}

impl CallOptions {
    pub fn into_provider_options(
        self,
        cancellation: CancellationToken,
        transport: Option<HttpTransportRef>,
    ) -> ProviderOptions {
        ProviderOptions {
            projection: self.projection,
            language: self.language,
            country: self.country,
            language_fallback: self.language_fallback,
            fallback_languages: self.fallback_languages,
            cancellation,
            transport,
        }
    }
}

/// A successful operation result. Optional partial errors and missing records
/// have the same meaning as in the original provider contract.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
pub enum ProviderReply {
    Search {
        foods: Vec<Food>,
        total_count: Option<u64>,
        next_cursor: Option<String>,
        partial_error: Option<SdkError>,
    },
    Barcode {
        foods: Vec<Food>,
        partial_error: Option<SdkError>,
    },
    Id {
        food: Option<Box<Food>>,
    },
    Batch {
        items: Vec<BatchItem>,
    },
}

/// The versioned request envelope serialized at the provider boundary.
#[derive(Clone, Serialize, Deserialize)]
pub struct ProviderCallPacket {
    version: PacketVersion,
    pub call: ProviderCall,
    pub options: CallOptions,
}

impl ProviderCallPacket {
    pub fn new(call: ProviderCall, options: CallOptions) -> Self {
        Self {
            version: PacketVersion,
            call,
            options,
        }
    }
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum OperationOutcome {
    Success { reply: ProviderReply },
    Failure { error: SdkError },
}

/// The versioned reply envelope, including typed failures of the operation.
#[derive(Clone, Serialize, Deserialize)]
pub struct ProviderReplyPacket {
    version: PacketVersion,
    outcome: OperationOutcome,
}

impl ProviderReplyPacket {
    pub fn new(result: Result<ProviderReply, SdkError>) -> Self {
        let outcome = match result {
            Ok(reply) => OperationOutcome::Success { reply },
            Err(error) => OperationOutcome::Failure { error },
        };
        Self {
            version: PacketVersion,
            outcome,
        }
    }

    pub fn into_result(self) -> Result<ProviderReply, SdkError> {
        match self.outcome {
            OperationOutcome::Success { reply } => Ok(reply),
            OperationOutcome::Failure { error } => Err(error),
        }
    }
}

/// Dispatch an already-routed operation through the shared provider contract.
/// Dropping the provider future on cancellation also releases attempt-local resources.
pub async fn execute(
    provider: &dyn FoodProvider,
    call: ProviderCall,
    options: &ProviderOptions,
) -> Result<ProviderReply, SdkError> {
    options
        .cancellation
        .run_until_cancelled(async {
            Ok(match call {
                ProviderCall::Search {
                    query,
                    page_size,
                    cursor,
                    filters,
                } => {
                    let request = ProviderSearchRequest {
                        query,
                        page_size,
                        cursor: cursor.map(ProviderCursor::new),
                        filters,
                    };
                    let page = provider.search(&request, options).await?;
                    ProviderReply::Search {
                        foods: page.foods,
                        total_count: page.total_count,
                        next_cursor: page.next_cursor.map(|cursor| cursor.as_str().to_owned()),
                        partial_error: page.partial_error,
                    }
                }
                ProviderCall::Barcode { gtin } => {
                    let result = provider.get_by_barcode(&gtin, options).await?;
                    ProviderReply::Barcode {
                        foods: result.foods,
                        partial_error: result.partial_error,
                    }
                }
                ProviderCall::Id { external_id } => ProviderReply::Id {
                    food: provider
                        .get_by_id(&external_id, options)
                        .await?
                        .map(Box::new),
                },
                ProviderCall::Batch { external_ids } => ProviderReply::Batch {
                    items: provider.get_batch(&external_ids, options).await?,
                },
            })
        })
        .await
        .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::{collections::BTreeSet, num::NonZeroU32};

    use futures::{executor::block_on, future::pending, join};
    use openfood_provider::{
        ProviderBarcodeResult, ProviderCapabilities, ProviderSearchPage, async_trait,
    };
    use openfood_types::{
        BatchItemOutcome, DataProfile, ErrorDetails, FoodDetails, FoodField, FoodIdentity,
        NutrientId, Provenance, RawData, Timestamp,
    };
    use serde_json::{from_slice, from_value, json, to_value, to_vec};

    use super::*;

    const CURSOR: &str = "some opaque token\0🌾";
    const RAW: &str = " \n{\"record\": 10.00, \"description\": \"café\"}\n";

    fn food(id: &str, gtin: Option<Gtin>) -> Food {
        Food::new(
            FoodIdentity::new("fixture", id, gtin).unwrap(),
            "Oats",
            Provenance::new(Timestamp::UNIX_EPOCH),
            FoodDetails {
                raw_data: Some(RawData::new(RAW)),
                ..FoodDetails::default()
            },
        )
        .unwrap()
    }

    fn rate_limit() -> SdkError {
        SdkError::with_details(
            ErrorCode::RateLimit,
            ErrorDetails {
                http_status: Some(429),
                retry_after_millis: Some(u64::MAX),
                ..ErrorDetails::default()
            },
        )
    }

    fn search(query: &str) -> ProviderCall {
        ProviderCall::Search {
            query: query.into(),
            page_size: NonZeroU32::new(7).unwrap(),
            cursor: Some(CURSOR.into()),
            filters: SearchFilters {
                brand: Some("Fixture".into()),
                ..SearchFilters::default()
            },
        }
    }

    struct Fixture;

    #[async_trait]
    impl FoodProvider for Fixture {
        fn id(&self) -> &str {
            "fixture"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities::default()
        }

        async fn search(
            &self,
            request: &ProviderSearchRequest,
            options: &ProviderOptions,
        ) -> Result<ProviderSearchPage, SdkError> {
            assert_eq!(request.query, "oats");
            assert_eq!(request.page_size.get(), 7);
            assert_eq!(request.cursor.as_ref().unwrap().as_str(), CURSOR);
            assert_eq!(request.filters.brand.as_deref(), Some("Fixture"));
            assert!(!options.projection.includes(FoodField::Brands));
            assert!(options.projection.includes(FoodField::Description));
            assert!(options.projection.includes(FoodField::Nutrition));
            assert!(options.projection.includes_raw_data());
            assert!(!options.projection.includes_extensions());
            assert_eq!(options.language.as_deref(), Some("tr"));
            assert_eq!(options.country.as_deref(), Some("TR"));
            assert_eq!(options.language_fallback, LanguageFallback::None);
            assert_eq!(options.fallback_languages, ["en", "de"]);
            Ok(ProviderSearchPage {
                foods: vec![food("0001", None)],
                total_count: Some(u64::MAX),
                next_cursor: Some(ProviderCursor::new(CURSOR)),
                partial_error: Some(rate_limit()),
            })
        }

        async fn get_by_barcode(
            &self,
            gtin: &Gtin,
            _options: &ProviderOptions,
        ) -> Result<ProviderBarcodeResult, SdkError> {
            assert_eq!(gtin.as_str(), "03017620422003");
            Ok(ProviderBarcodeResult {
                foods: vec![food("0001", Some(gtin.clone()))],
                partial_error: Some(rate_limit()),
            })
        }

        async fn get_by_id(
            &self,
            id: &str,
            _options: &ProviderOptions,
        ) -> Result<Option<Food>, SdkError> {
            match id {
                "pending" => pending().await,
                "0001" => Ok(Some(food(id, None))),
                "missing" => Ok(None),
                "failure" => Err(rate_limit()),
                _ => panic!("unexpected external ID"),
            }
        }

        async fn get_batch(
            &self,
            ids: &[String],
            _options: &ProviderOptions,
        ) -> Result<Vec<BatchItem>, SdkError> {
            assert_eq!(ids, ["0001", "unknown", "0001"]);
            Ok(ids
                .iter()
                .map(|id| {
                    BatchItem::new(
                        id,
                        if id == "0001" {
                            BatchItemOutcome::Found {
                                food: Box::new(food(id, None)),
                            }
                        } else {
                            BatchItemOutcome::NotFound
                        },
                    )
                })
                .collect())
        }
    }

    fn run(call: ProviderCall, options: &ProviderOptions) -> Result<ProviderReply, SdkError> {
        let packet = ProviderCallPacket::new(call, CallOptions::from(options));
        let incoming: ProviderCallPacket = from_slice(&to_vec(&packet).unwrap()).unwrap();
        let options = incoming
            .options
            .into_provider_options(options.cancellation.clone(), None);
        let result = block_on(execute(&Fixture, incoming.call, &options));
        let outgoing = ProviderReplyPacket::new(result);
        from_slice::<ProviderReplyPacket>(&to_vec(&outgoing).unwrap())
            .unwrap()
            .into_result()
    }

    #[test]
    fn packets_preserve_versions_and_refuse_incompatible_versions() {
        let request = ProviderCallPacket::new(search("oats"), CallOptions::default());
        let mut body = to_value(&request).unwrap();
        assert_eq!(body["version"], crate::VERSION);
        assert_eq!(body["call"]["operation"], "search");
        assert_eq!(body["call"]["cursor"], CURSOR);
        body["version"] = json!(crate::VERSION + 1);
        assert!(from_value::<ProviderCallPacket>(body).is_err());
        let result = ProviderReplyPacket::new(Err(rate_limit()));
        let mut body = to_value(&result).unwrap();
        assert_eq!(body["version"], crate::VERSION);
        assert_eq!(body["outcome"]["status"], "failure");
        assert_eq!(
            body["outcome"]["error"]["details"]["retry_after_millis"],
            u64::MAX
        );
        body.as_object_mut().unwrap().remove("version");
        assert!(from_value::<ProviderReplyPacket>(body).is_err());
    }

    #[test]
    fn dispatch_uses_exact_options_and_preserves_provider_meaning() {
        let options = ProviderOptions {
            projection: FoodProjection::new(
                DataProfile::Full,
                Some(BTreeSet::from([FoodField::Description])),
                Some(BTreeSet::from([NutrientId::new("protein").unwrap()])),
                false,
                true,
            ),
            language: Some("tr".into()),
            country: Some("TR".into()),
            language_fallback: LanguageFallback::None,
            fallback_languages: vec!["en".into(), "de".into()],
            ..ProviderOptions::default()
        };
        let ProviderReply::Search {
            foods,
            total_count,
            next_cursor,
            partial_error,
        } = run(search("oats"), &options).unwrap()
        else {
            panic!("expected search reply");
        };
        assert_eq!(
            foods[0]
                .details()
                .raw_data
                .as_ref()
                .unwrap()
                .as_str()
                .as_bytes(),
            RAW.as_bytes()
        );
        assert_eq!(foods[0].identity().external_id(), "0001");
        assert_eq!(total_count, Some(u64::MAX));
        assert_eq!(next_cursor.as_deref(), Some(CURSOR));
        assert_eq!(partial_error, Some(rate_limit()));

        let gtin = Gtin::parse("3017620422003").unwrap();
        let ProviderReply::Barcode {
            foods,
            partial_error,
        } = run(ProviderCall::Barcode { gtin: gtin.clone() }, &options).unwrap()
        else {
            panic!("expected barcode reply");
        };
        assert_eq!(foods[0].gtin(), Some(&gtin));
        assert_eq!(partial_error, Some(rate_limit()));
        let ProviderReply::Id { food: Some(found) } = run(
            ProviderCall::Id {
                external_id: "0001".into(),
            },
            &options,
        )
        .unwrap() else {
            panic!("expected ID match");
        };
        assert_eq!(found.identity().external_id(), "0001");
        assert!(matches!(
            run(
                ProviderCall::Id {
                    external_id: "missing".into()
                },
                &options
            ),
            Ok(ProviderReply::Id { food: None })
        ));
        assert_eq!(
            run(
                ProviderCall::Id {
                    external_id: "failure".into()
                },
                &options
            )
            .err(),
            Some(rate_limit())
        );
        let ProviderReply::Batch { items } = run(
            ProviderCall::Batch {
                external_ids: vec!["0001".into(), "unknown".into(), "0001".into()],
            },
            &options,
        )
        .unwrap() else {
            panic!("expected batch reply");
        };
        assert_eq!(items[0], items[2]);
        assert_eq!(items[1].external_id(), "unknown");
        assert_eq!(items[1].outcome(), &BatchItemOutcome::NotFound);
    }

    #[test]
    fn dispatch_observes_cancellation_of_a_pending_provider() {
        let options = ProviderOptions::default();
        let (result, ()) = block_on(async {
            join!(
                execute(
                    &Fixture,
                    ProviderCall::Id {
                        external_id: "pending".into()
                    },
                    &options
                ),
                async {
                    options.cancellation.cancel();
                },
            )
        });
        assert_eq!(result.err().unwrap().code(), ErrorCode::Cancelled);
        assert_eq!(
            run(search("provider called after pre-cancellation"), &options)
                .err()
                .unwrap()
                .code(),
            ErrorCode::Cancelled
        );
    }
}
