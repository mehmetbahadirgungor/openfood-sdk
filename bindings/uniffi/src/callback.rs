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

use crate::{BridgeError, Cancellation};

pub(crate) struct ForeignProvider {
    pub(crate) id: String,
    pub(crate) capabilities: ProviderCapabilities,
    pub(crate) limits: ProviderLimits,
    pub(crate) callback: Arc<dyn HostCallback>,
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

#[uniffi::export(with_foreign)]
#[async_trait]
pub trait HostCallback: Send + Sync {
    async fn call(
        &self,
        packet: String,
        cancellation: Arc<Cancellation>,
    ) -> Result<String, BridgeError>;
}

pub(crate) struct ForeignRanker(pub(crate) Arc<dyn HostCallback>);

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
    callback: &Arc<dyn HostCallback>,
    request: String,
    cancellation: &CancellationToken,
) -> Result<String, SdkError> {
    let token = cancellation.child_token();
    let _cancel_on_drop = token.clone().drop_guard();
    if token.is_cancelled() {
        return Err(SdkError::new(ErrorCode::Cancelled));
    }
    callback
        .call(request, Arc::new(Cancellation(token)))
        .await
        .map_err(|failure| match failure {
            BridgeError::Failure { payload } => {
                decode(&payload).unwrap_or_else(|_| parse_error(()))
            }
        })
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
