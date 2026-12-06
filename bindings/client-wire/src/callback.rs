//! Shared provider and ranking packets for native host callbacks.

use std::sync::Arc;

use openfood::{
    AsyncRanker, BatchItem, CancellationToken, ErrorCode, Food, FoodProvider, Gtin,
    ProviderCapabilities, RankingCandidate, SdkError, async_trait,
    provider::{
        ProviderBarcodeResult, ProviderCursor, ProviderLimits, ProviderOptions, ProviderSearchPage,
        ProviderSearchRequest,
    },
};
use openfood_provider_wire::{
    codec,
    operation::{
        CallOptions, ProviderCall, ProviderCallPacket, ProviderReply, ProviderReplyPacket,
    },
};

pub struct ForeignProvider {
    pub id: String,
    pub capabilities: ProviderCapabilities,
    pub limits: ProviderLimits,
    pub callback: Arc<dyn HostPacketCallback>,
}

impl ForeignProvider {
    async fn call(
        &self,
        call: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        let packet = ProviderCallPacket::new(call, CallOptions::from(options));
        let request = encode(&packet)?;
        let reply = invoke(&self.callback, request, &options.cancellation).await?;
        let reply: ProviderReplyPacket = decode(&reply).map_err(parse_error)?;
        reply.into_result()
    }
}

#[async_trait]
impl FoodProvider for ForeignProvider {
    fn id(&self) -> &str {
        &self.id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.capabilities
    }

    fn limits(&self) -> ProviderLimits {
        self.limits.clone()
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let reply = self
            .call(
                ProviderCall::Search {
                    query: request.query.clone(),
                    page_size: request.page_size,
                    cursor: request
                        .cursor
                        .as_ref()
                        .map(|cursor| cursor.as_str().to_owned()),
                    filters: request.filters.clone(),
                },
                options,
            )
            .await?;
        let ProviderReply::Search {
            foods,
            total_count,
            next_cursor,
            partial_error,
        } = reply
        else {
            return Err(parse_error(()));
        };
        Ok(ProviderSearchPage {
            foods,
            total_count,
            next_cursor: next_cursor.map(ProviderCursor::new),
            partial_error,
        })
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let reply = self
            .call(ProviderCall::Barcode { gtin: gtin.clone() }, options)
            .await?;
        let ProviderReply::Barcode {
            foods,
            partial_error,
        } = reply
        else {
            return Err(parse_error(()));
        };
        Ok(ProviderBarcodeResult {
            foods,
            partial_error,
        })
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let reply = self
            .call(
                ProviderCall::Id {
                    external_id: external_id.to_owned(),
                },
                options,
            )
            .await?;
        let ProviderReply::Id { food } = reply else {
            return Err(parse_error(()));
        };
        Ok(food.map(|food| *food))
    }

    async fn get_batch(
        &self,
        external_ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        let reply = self
            .call(
                ProviderCall::Batch {
                    external_ids: external_ids.to_vec(),
                },
                options,
            )
            .await?;
        let ProviderReply::Batch { items } = reply else {
            return Err(parse_error(()));
        };
        Ok(items)
    }
}

/// An async host callback that exchanges bounded SDK packets.
#[async_trait]
pub trait HostPacketCallback: Send + Sync {
    async fn call(
        &self,
        packet: String,
        cancellation: CancellationToken,
    ) -> Result<String, SdkError>;
}

pub struct ForeignRanker(pub Arc<dyn HostPacketCallback>);

#[derive(serde::Serialize)]
struct RankRequest<'a> {
    query: &'a str,
    candidates: Vec<Candidate<'a>>,
}

#[derive(serde::Serialize)]
struct Candidate<'a> {
    food: &'a Food,
    priority: i32,
}

#[derive(serde::Deserialize)]
#[serde(tag = "status", rename_all = "snake_case", deny_unknown_fields)]
enum RankReply {
    Success { scores: Vec<i64> },
    Failure { error: SdkError },
}

#[async_trait]
impl AsyncRanker for ForeignRanker {
    async fn score(
        &self,
        candidates: &[RankingCandidate],
        query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError> {
        let request = RankRequest {
            query,
            candidates: candidates
                .iter()
                .map(|entry| Candidate {
                    food: &entry.food,
                    priority: entry.priority,
                })
                .collect(),
        };
        let response = invoke(&self.0, encode(&request)?, cancellation).await?;
        match decode(&response).map_err(parse_error)? {
            RankReply::Success { scores } => Ok(scores),
            RankReply::Failure { error } => Err(error),
        }
    }
}

async fn invoke(
    callback: &Arc<dyn HostPacketCallback>,
    request: String,
    cancellation: &CancellationToken,
) -> Result<String, SdkError> {
    let token = cancellation.child_token();
    let _cancel_on_drop = token.clone().drop_guard();
    if token.is_cancelled() {
        return Err(SdkError::new(ErrorCode::Cancelled));
    }
    token
        .clone()
        .run_until_cancelled(callback.call(request, token))
        .await
        .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?
}

fn encode(value: &impl serde::Serialize) -> Result<String, SdkError> {
    String::from_utf8(codec::encode(value)?).map_err(parse_error)
}

fn decode<T: serde::de::DeserializeOwned>(packet: &str) -> Result<T, SdkError> {
    if packet.len() > codec::MAX_PACKET_BYTES {
        return Err(parse_error(()));
    }
    serde_json::from_str(packet).map_err(parse_error)
}

fn parse_error(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::Parse)
}

#[cfg(test)]
mod tests {
    use std::{
        future::pending,
        pin::Pin,
        task::{Context, Poll, Waker},
    };

    use super::*;

    struct StalledCallback;

    #[async_trait]
    impl HostPacketCallback for StalledCallback {
        async fn call(
            &self,
            _packet: String,
            _cancellation: CancellationToken,
        ) -> Result<String, SdkError> {
            pending().await
        }
    }

    #[test]
    fn cancellation_interrupts_a_callback_that_ignores_the_token() {
        let callback: Arc<dyn HostPacketCallback> = Arc::new(StalledCallback);
        let cancellation = CancellationToken::new();
        let mut future: Pin<Box<_>> = Box::pin(invoke(&callback, String::new(), &cancellation));
        let mut cx = Context::from_waker(Waker::noop());
        assert!(matches!(future.as_mut().poll(&mut cx), Poll::Pending));
        cancellation.cancel();
        match future.as_mut().poll(&mut cx) {
            Poll::Ready(Err(error)) => assert_eq!(error.code(), ErrorCode::Cancelled),
            other => panic!("expected cancellation failure, got {other:?}"),
        }
    }

    struct StubCallback {
        response: Result<String, SdkError>,
    }

    #[async_trait]
    impl HostPacketCallback for StubCallback {
        async fn call(
            &self,
            _packet: String,
            _cancellation: CancellationToken,
        ) -> Result<String, SdkError> {
            self.response.clone()
        }
    }

    fn poll_ready<T>(mut future: impl std::future::Future<Output = T> + Unpin) -> T {
        let mut cx = Context::from_waker(Waker::noop());
        match Pin::new(&mut future).poll(&mut cx) {
            Poll::Ready(value) => value,
            Poll::Pending => panic!("stub callback future must complete immediately"),
        }
    }

    #[test]
    fn foreign_provider_and_ranker_handle_valid_mismatched_and_error_replies() {
        let ok_search = StubCallback {
            response: encode(&ProviderReplyPacket::new(Ok(ProviderReply::Search {
                foods: Vec::new(),
                total_count: Some(0),
                next_cursor: None,
                partial_error: None,
            }))),
        };
        let provider = ForeignProvider {
            id: "stub".into(),
            capabilities: ProviderCapabilities {
                text_search: true,
                barcode_lookup: true,
                id_lookup: true,
                batch_lookup: true,
                ..Default::default()
            },
            limits: ProviderLimits::default(),
            callback: Arc::new(ok_search),
        };
        let options = ProviderOptions::default();
        let search_req = ProviderSearchRequest {
            query: "oats".into(),
            page_size: std::num::NonZero::new(10).unwrap(),
            cursor: Some(ProviderCursor::new("c1")),
            filters: Default::default(),
        };
        assert!(poll_ready(provider.search(&search_req, &options)).is_ok());

        // Mismatched reply operation maps to ErrorCode::Parse on barcode/id/batch.
        let gtin = Gtin::parse("0036000291452").unwrap();
        assert_eq!(
            poll_ready(provider.get_by_barcode(&gtin, &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
        assert_eq!(
            poll_ready(provider.get_by_id("1", &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
        assert_eq!(
            poll_ready(provider.get_batch(&["1".into()], &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );

        let ok_barcode = ForeignProvider {
            id: "stub".into(),
            capabilities: provider.capabilities,
            limits: ProviderLimits::default(),
            callback: Arc::new(StubCallback {
                response: encode(&ProviderReplyPacket::new(Ok(ProviderReply::Barcode {
                    foods: Vec::new(),
                    partial_error: None,
                }))),
            }),
        };
        assert!(poll_ready(ok_barcode.get_by_barcode(&gtin, &options)).is_ok());

        let ok_id = ForeignProvider {
            id: "stub".into(),
            capabilities: provider.capabilities,
            limits: ProviderLimits::default(),
            callback: Arc::new(StubCallback {
                response: encode(&ProviderReplyPacket::new(Ok(ProviderReply::Id {
                    food: None,
                }))),
            }),
        };
        assert!(
            poll_ready(ok_id.get_by_id("1", &options))
                .unwrap()
                .is_none()
        );

        let ok_batch = ForeignProvider {
            id: "stub".into(),
            capabilities: provider.capabilities,
            limits: ProviderLimits::default(),
            callback: Arc::new(StubCallback {
                response: encode(&ProviderReplyPacket::new(Ok(ProviderReply::Batch {
                    items: Vec::new(),
                }))),
            }),
        };
        assert!(
            poll_ready(ok_batch.get_batch(&["1".into()], &options))
                .unwrap()
                .is_empty()
        );

        // Search mismatch and ForeignRanker success/failure/oversized response.
        assert_eq!(
            poll_ready(ok_batch.search(&search_req, &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );

        let ranker = ForeignRanker(Arc::new(StubCallback {
            response: Ok(r#"{"status":"success","scores":[42]}"#.to_owned()),
        }));
        let scores = poll_ready(ranker.score(&[], "oats", &CancellationToken::new())).unwrap();
        assert_eq!(scores, vec![42]);

        let failing_ranker = ForeignRanker(Arc::new(StubCallback {
            response: Ok(r#"{"status":"failure","error":{"code":"invalid_request"}}"#.to_owned()),
        }));
        assert_eq!(
            poll_ready(failing_ranker.score(&[], "oats", &CancellationToken::new()))
                .unwrap_err()
                .code(),
            ErrorCode::InvalidRequest
        );

        let oversized_ranker = ForeignRanker(Arc::new(StubCallback {
            response: Ok("x".repeat(codec::MAX_PACKET_BYTES + 1)),
        }));
        assert_eq!(
            poll_ready(oversized_ranker.score(&[], "oats", &CancellationToken::new()))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
    }
}
