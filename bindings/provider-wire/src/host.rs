//! Host-side dispatch for independently compiled providers.

use std::{
    collections::BTreeSet,
    sync::atomic::{AtomicUsize, Ordering},
};

#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use futures::{
    StreamExt,
    stream::{self, TryStreamExt},
};
use openfood_provider::{
    FoodProvider, HttpRequest, ProviderBarcodeResult, ProviderCapabilities, ProviderCursor,
    ProviderLimits, ProviderOptions, ProviderPlatform, ProviderRef, ProviderSearchPage,
    ProviderSearchRequest, async_trait,
};
use openfood_types::{BatchItem, ErrorCode, Food, Gtin, SdkError};

use crate::{
    ProviderManifest,
    driver::{
        HttpExchangeOutcome, HttpExchangeReplies, HttpExchangeReply, ProviderFrame, ProviderStep,
    },
    operation::{CallOptions, ProviderCall, ProviderCallPacket, ProviderReply},
    transport::TransportResponse,
};

/// One configured provider module and its verified registry metadata.
pub trait ProviderModule: ProviderPlatform {
    fn manifest(&self) -> &ProviderManifest;

    /// Prepares a session whose first advance receives an empty HTTP reply batch.
    fn start(&self, packet: ProviderCallPacket) -> Result<Box<dyn ProviderSession>, SdkError>;
}

/// An in-flight operation. Dropping the session releases it on the provider side.
pub trait ProviderSession: ProviderPlatform {
    /// Returns the next HTTP request batch or the completed operation.
    fn advance(&mut self, replies: HttpExchangeReplies) -> Result<ProviderFrame, SdkError>;
}

const MAX_FRAME_ROUNDS: usize = 32;
const MAX_REQUESTS_PER_FRAME: usize = 16;
const MAX_CONCURRENT_EXCHANGES: usize = 4;
const MAX_TOTAL_RESPONSE_BYTES_PER_FRAME: usize = 8 * 1024 * 1024;

/// Adapts a loaded module to the core provider contract using the host's HTTP transport.
pub fn into_provider(module: impl ProviderModule + 'static) -> ProviderRef {
    Shared::new(HostedProvider { module })
}

struct HostedProvider<M> {
    module: M,
}

impl<M: ProviderModule> HostedProvider<M> {
    async fn dispatch(
        &self,
        call: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        options
            .cancellation
            .run_until_cancelled(self.drive(call, options))
            .await
            .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?
    }

    async fn drive(
        &self,
        call: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        let mut operation = self
            .module
            .start(ProviderCallPacket::new(call, CallOptions::from(options)))?;
        let mut replies = HttpExchangeReplies::new(Vec::new());
        let mut last_exchange = 0;
        let mut rounds = 0usize;
        loop {
            let frame = operation.advance(replies)?;
            let requests = match frame.step {
                ProviderStep::Http { requests } => requests,
                ProviderStep::Complete { reply } => return reply.into_result(),
            };
            rounds += 1;
            if rounds > MAX_FRAME_ROUNDS
                || requests.is_empty()
                || requests.len() > MAX_REQUESTS_PER_FRAME
            {
                return Err(parse_error());
            }
            let mut ids = BTreeSet::new();
            if requests
                .iter()
                .any(|exchange| exchange.id.get() <= last_exchange || !ids.insert(exchange.id))
            {
                return Err(parse_error());
            }
            last_exchange = ids.last().expect("HTTP frame is nonempty").get();
            let transport = options
                .transport
                .as_ref()
                .ok_or_else(|| SdkError::new(ErrorCode::UnsupportedOperation))?;
            let total_response_bytes = AtomicUsize::new(0);
            let total_bytes = &total_response_bytes;
            let batch: Vec<HttpExchangeReply> = stream::iter(requests)
                .map(|exchange| async move {
                    let outcome = match HttpRequest::try_from(exchange.request) {
                        Ok(request) => match transport.send(request, &options.cancellation).await {
                            Ok(response) => {
                                let len = response.body().len();
                                if total_bytes
                                    .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |used| {
                                        used.checked_add(len).filter(|next| {
                                            *next <= MAX_TOTAL_RESPONSE_BYTES_PER_FRAME
                                        })
                                    })
                                    .is_err()
                                {
                                    return Err(parse_error());
                                }
                                HttpExchangeOutcome::Response {
                                    response: TransportResponse::from(&response),
                                }
                            }
                            Err(error) => HttpExchangeOutcome::Failure { error },
                        },
                        Err(error) => HttpExchangeOutcome::Failure { error },
                    };
                    Ok(HttpExchangeReply {
                        id: exchange.id,
                        outcome,
                    })
                })
                .buffer_unordered(MAX_CONCURRENT_EXCHANGES)
                .try_collect()
                .await?;
            replies = HttpExchangeReplies::new(batch);
        }
    }
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl<M: ProviderModule> FoodProvider for HostedProvider<M> {
    fn id(&self) -> &str {
        &self.module.manifest().id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.module.manifest().capabilities
    }

    fn limits(&self) -> ProviderLimits {
        self.module.manifest().limits.clone()
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let reply = self
            .dispatch(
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
        if let ProviderReply::Search {
            foods,
            total_count,
            next_cursor,
            partial_error,
        } = reply
        {
            return Ok(ProviderSearchPage {
                foods,
                total_count,
                next_cursor: next_cursor.map(ProviderCursor::new),
                partial_error,
            });
        }
        Err(parse_error())
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let reply = self
            .dispatch(ProviderCall::Barcode { gtin: gtin.clone() }, options)
            .await?;
        if let ProviderReply::Barcode {
            foods,
            partial_error,
        } = reply
        {
            return Ok(ProviderBarcodeResult {
                foods,
                partial_error,
            });
        }
        Err(parse_error())
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let reply = self
            .dispatch(
                ProviderCall::Id {
                    external_id: external_id.to_owned(),
                },
                options,
            )
            .await?;
        if let ProviderReply::Id { food } = reply {
            return Ok(food.map(|food| *food));
        }
        Err(parse_error())
    }

    async fn get_batch(
        &self,
        external_ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        let reply = self
            .dispatch(
                ProviderCall::Batch {
                    external_ids: external_ids.to_vec(),
                },
                options,
            )
            .await?;
        if let ProviderReply::Batch { items } = reply {
            return Ok(items);
        }
        Err(parse_error())
    }
}

fn parse_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::{
        num::NonZeroU32,
        sync::Arc,
        sync::atomic::{AtomicUsize, Ordering},
        task::{Context, Poll},
    };

    use futures::executor::block_on;
    use http::{HeaderMap, Method, StatusCode};
    use openfood_provider::{CancellationToken, HttpResponse, HttpTransport};
    use url::Url;

    use super::*;
    use crate::{driver::HttpExchangeRequest, transport::TransportRequest};

    struct ScriptedModule {
        manifest: ProviderManifest,
        steps: fn(usize) -> ProviderStep,
    }

    impl ProviderModule for ScriptedModule {
        fn manifest(&self) -> &ProviderManifest {
            &self.manifest
        }

        fn start(&self, _packet: ProviderCallPacket) -> Result<Box<dyn ProviderSession>, SdkError> {
            Ok(Box::new(ScriptedSession {
                round: 0,
                steps: self.steps,
            }))
        }
    }

    struct ScriptedSession {
        round: usize,
        steps: fn(usize) -> ProviderStep,
    }

    impl ProviderSession for ScriptedSession {
        fn advance(&mut self, _replies: HttpExchangeReplies) -> Result<ProviderFrame, SdkError> {
            let step = (self.steps)(self.round);
            self.round += 1;
            Ok(ProviderFrame::new(step))
        }
    }

    struct TrackingTransport {
        active: AtomicUsize,
        peak: AtomicUsize,
        response_bytes: usize,
    }

    #[async_trait]
    impl HttpTransport for TrackingTransport {
        async fn send(
            &self,
            _request: HttpRequest,
            _cancellation: &CancellationToken,
        ) -> Result<HttpResponse, SdkError> {
            let current = self.active.fetch_add(1, Ordering::SeqCst) + 1;
            self.peak.fetch_max(current, Ordering::SeqCst);
            let mut ready = false;
            std::future::poll_fn(|cx: &mut Context<'_>| {
                if ready {
                    Poll::Ready(())
                } else {
                    ready = true;
                    cx.waker().wake_by_ref();
                    Poll::Pending
                }
            })
            .await;
            self.active.fetch_sub(1, Ordering::SeqCst);
            Ok(HttpResponse::new(
                StatusCode::OK,
                HeaderMap::new(),
                vec![b'a'; self.response_bytes],
            ))
        }
    }

    fn manifest() -> ProviderManifest {
        struct Empty;
        impl FoodProvider for Empty {
            fn id(&self) -> &str {
                "fixture"
            }

            fn capabilities(&self) -> ProviderCapabilities {
                ProviderCapabilities {
                    id_lookup: true,
                    ..ProviderCapabilities::default()
                }
            }
        }
        ProviderManifest::from_provider(&Empty)
    }

    fn make_request(id: u32) -> HttpExchangeRequest {
        let req = HttpRequest::new(
            Method::GET,
            Url::parse("https://provider.example/item").unwrap(),
        )
        .unwrap();
        HttpExchangeRequest {
            id: NonZeroU32::new(id).unwrap(),
            request: TransportRequest::from(&req),
        }
    }

    fn options_with(response_bytes: usize) -> (Arc<TrackingTransport>, ProviderOptions) {
        let transport = Arc::new(TrackingTransport {
            active: AtomicUsize::new(0),
            peak: AtomicUsize::new(0),
            response_bytes,
        });
        let options = ProviderOptions {
            transport: Some(transport.clone()),
            ..ProviderOptions::default()
        };
        (transport, options)
    }

    #[test]
    fn host_rejects_excessive_frame_rounds_and_requests_per_frame() {
        let too_many_rounds = into_provider(ScriptedModule {
            manifest: manifest(),
            steps: |round| ProviderStep::Http {
                requests: vec![make_request(round as u32 + 1)],
            },
        });
        let (_, options) = options_with(4);
        assert_eq!(
            block_on(too_many_rounds.get_by_id("1", &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );

        let too_many_requests = into_provider(ScriptedModule {
            manifest: manifest(),
            steps: |_| ProviderStep::Http {
                requests: (1..=MAX_REQUESTS_PER_FRAME + 1)
                    .map(|idx| make_request(idx as u32))
                    .collect(),
            },
        });
        assert_eq!(
            block_on(too_many_requests.get_by_id("1", &options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
    }

    #[test]
    fn host_bounds_exchange_concurrency_and_total_response_bytes_per_frame() {
        let bounded_batch = into_provider(ScriptedModule {
            manifest: manifest(),
            steps: |round| {
                if round == 0 {
                    ProviderStep::Http {
                        requests: (1..=MAX_REQUESTS_PER_FRAME)
                            .map(|idx| make_request(idx as u32))
                            .collect(),
                    }
                } else {
                    ProviderStep::Complete {
                        reply: crate::operation::ProviderReplyPacket::new(Ok(ProviderReply::Id {
                            food: None,
                        })),
                    }
                }
            },
        });
        let (transport, options) = options_with(64);
        assert!(
            block_on(bounded_batch.get_by_id("1", &options))
                .unwrap()
                .is_none()
        );
        assert!(transport.peak.load(Ordering::SeqCst) <= MAX_CONCURRENT_EXCHANGES);
        assert_eq!(
            transport.peak.load(Ordering::SeqCst),
            MAX_CONCURRENT_EXCHANGES
        );

        // 3 exchanges of 3 MiB each = 9 MiB > MAX_TOTAL_RESPONSE_BYTES_PER_FRAME (8 MiB).
        let oversized_frame = into_provider(ScriptedModule {
            manifest: manifest(),
            steps: |_| ProviderStep::Http {
                requests: (1..=3).map(make_request).collect(),
            },
        });
        let (_, big_options) = options_with(3 * 1024 * 1024);
        assert_eq!(
            block_on(oversized_frame.get_by_id("1", &big_options))
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
    }
}
