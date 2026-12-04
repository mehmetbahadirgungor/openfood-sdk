#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use flutter_rust_bridge::DartFnFuture;
use openfood::{
    AsyncRanker, AsyncRankerRef, CancellationToken, Food, RankingCandidate, SdkError, async_trait,
};
use serde::Serialize;

use crate::{
    api::{BridgeCancellation, BridgeRankerRequest, BridgeRankerResponse},
    wire::{encode, parse_error, receive_dart_reply},
};

#[derive(Serialize)]
struct Candidate<'a> {
    food: &'a Food,
    priority: i32,
}

type DartCallback = dyn Fn(BridgeRankerRequest, BridgeCancellation) -> DartFnFuture<BridgeRankerResponse>
    + Send
    + Sync;

pub(crate) struct DartRanker(Box<DartCallback>);

impl DartRanker {
    pub(crate) fn into_ranker(
        callback: impl Fn(BridgeRankerRequest, BridgeCancellation) -> DartFnFuture<BridgeRankerResponse>
        + Send
        + Sync
        + 'static,
    ) -> AsyncRankerRef {
        Shared::new(Self(Box::new(callback)))
    }
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl AsyncRanker for DartRanker {
    async fn score(
        &self,
        candidates: &[RankingCandidate],
        query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError> {
        let candidates: Vec<_> = candidates
            .iter()
            .map(|record| Candidate {
                food: &record.food,
                priority: record.priority,
            })
            .collect();
        let request = BridgeRankerRequest {
            query: query.to_owned(),
            candidates_json: encode(&candidates)?,
        };
        let reply = receive_dart_reply((self.0)(
            request,
            BridgeCancellation {
                token: cancellation.child_token(),
            },
        ))
        .await?;
        match (reply.scores, reply.error) {
            (Some(scores), None) => scores
                .into_iter()
                .map(|score| score.parse().map_err(parse_error))
                .collect(),
            (None, Some(error)) => Err(error.into()),
            _ => Err(parse_error(())),
        }
    }
}
