use std::sync::Mutex;

use openfood::{
    AsyncRanker, CancellationToken, ErrorCode, Food, RankingCandidate, SdkError, async_trait,
};
use pyo3::{PyTraverseError, PyVisit, prelude::*};
use serde::{Deserialize, Serialize};

use crate::callback::{invoke, parse_error};

pub(crate) struct PythonRanker(Mutex<Option<Py<PyAny>>>);

impl PythonRanker {
    pub(crate) fn new(callback: Py<PyAny>) -> Self {
        Self(Mutex::new(Some(callback)))
    }

    pub(crate) fn traverse(&self, visit: &PyVisit<'_>) -> Result<(), PyTraverseError> {
        if let Some(callback) = self.0.lock().expect("ranker lock poisoned").as_ref() {
            visit.call(callback)?;
        }
        Ok(())
    }

    pub(crate) fn clear(&self) {
        let callback = self.0.lock().expect("ranker lock poisoned").take();
        drop(callback);
    }
}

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
    Success { scores: Vec<i64> },
    Failure { error: SdkError },
}

#[async_trait]
impl AsyncRanker for PythonRanker {
    async fn score(
        &self,
        candidates: &[RankingCandidate],
        query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError> {
        let callback = Python::attach(|py| {
            self.0
                .lock()
                .expect("ranker lock poisoned")
                .as_ref()
                .map(|callback| callback.clone_ref(py))
        })
        .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?;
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
        let request = serde_json::to_string(&request).map_err(|_| parse_error())?;
        let reply = invoke(&callback, request, cancellation).await?;
        match serde_json::from_str(&reply).map_err(|_| parse_error())? {
            Reply::Success { scores } => Ok(scores),
            Reply::Failure { error } => Err(error),
        }
    }
}
