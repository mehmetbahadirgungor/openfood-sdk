//! Host-side dispatch for independently compiled providers.

use std::collections::BTreeSet;

#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use futures::{StreamExt, stream::FuturesUnordered};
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
        loop {
            let frame = operation.advance(replies)?;
            let requests = match frame.step {
                ProviderStep::Http { requests } => requests,
                ProviderStep::Complete { reply } => return reply.into_result(),
            };
            if requests.is_empty() {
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
            let exchanges = requests
                .into_iter()
                .map(|exchange| async move {
                    let outcome = match HttpRequest::try_from(exchange.request) {
                        Ok(request) => match transport.send(request, &options.cancellation).await {
                            Ok(response) => HttpExchangeOutcome::Response {
                                response: TransportResponse::from(&response),
                            },
                            Err(error) => HttpExchangeOutcome::Failure { error },
                        },
                        Err(error) => HttpExchangeOutcome::Failure { error },
                    };
                    HttpExchangeReply {
                        id: exchange.id,
                        outcome,
                    }
                })
                .collect::<FuturesUnordered<_>>();
            replies = HttpExchangeReplies::new(exchanges.collect().await);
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
