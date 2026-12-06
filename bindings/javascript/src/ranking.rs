use openfood::{AsyncRanker, CancellationToken, Food, RankingCandidate, SdkError, async_trait};
use openfood_provider_wire::javascript::{decode, encode};
use serde::{Deserialize, Serialize};

use crate::bridge_callback::{HostCallback, parse_error};

pub(crate) struct HostRanker<C>(pub(crate) C);

#[derive(Serialize)]
struct Request<'a> {
    query: &'a str,
    candidates: Vec<Candidate<'a>>,
}

#[derive(Serialize)]
struct Candidate<'a> {
    food: &'a Food,
    priority: i32,
}

#[derive(Deserialize)]
#[serde(tag = "status", rename_all = "snake_case", deny_unknown_fields)]
enum Reply {
    Success { scores: Vec<String> },
    Failure { error: SdkError },
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl<C: HostCallback> AsyncRanker for HostRanker<C> {
    async fn score(
        &self,
        candidates: &[RankingCandidate],
        query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError> {
        let request = Request {
            query,
            candidates: candidates
                .iter()
                .map(|candidate| Candidate {
                    food: &candidate.food,
                    priority: candidate.priority,
                })
                .collect(),
        };
        let request = encode(&request).map_err(parse_error)?;
        let response = self.0.invoke(request, cancellation).await?;
        match decode(&response).map_err(parse_error)? {
            Reply::Success { scores } => scores
                .into_iter()
                .map(|score| score.parse().map_err(parse_error))
                .collect(),
            Reply::Failure { error } => Err(error),
        }
    }
}
