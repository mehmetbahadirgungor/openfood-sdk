//! Stepwise dispatch for providers whose asynchronous work is driven by host HTTP replies.

use std::{
    collections::{BTreeMap, btree_map::Entry},
    future::{Future, poll_fn},
    num::{NonZeroU32, NonZeroUsize},
    pin::Pin,
    sync::Mutex,
    task::{Context, Poll, Waker},
};

#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, ProviderRef, async_trait,
};
use openfood_types::{ErrorCode, SdkError};
use serde::{Deserialize, Serialize};

use crate::{
    PacketVersion,
    operation::{ProviderCallPacket, ProviderReply, ProviderReplyPacket, execute},
    transport::{TransportRequest, TransportResponse},
};

/// One request to execute with the host's shared HTTP transport.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HttpExchangeRequest {
    pub id: NonZeroU32,
    pub request: TransportRequest,
}

/// The host result of an individual HTTP request, including transport failures.
#[derive(Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum HttpExchangeOutcome {
    Response { response: TransportResponse },
    Failure { error: SdkError },
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HttpExchangeReply {
    pub id: NonZeroU32,
    pub outcome: HttpExchangeOutcome,
}

/// Replies to the previous frame, supplied as one batch in any order. Supply
/// an empty batch to begin an operation.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HttpExchangeReplies {
    version: PacketVersion,
    replies: Vec<HttpExchangeReply>,
}

impl HttpExchangeReplies {
    pub fn new(replies: Vec<HttpExchangeReply>) -> Self {
        Self {
            version: PacketVersion,
            replies,
        }
    }
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum ProviderStep {
    Http { requests: Vec<HttpExchangeRequest> },
    Complete { reply: ProviderReplyPacket },
}

/// Either a nonempty batch of HTTP requests or the final provider reply.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProviderFrame {
    version: PacketVersion,
    pub step: ProviderStep,
}

#[cfg(all(test, not(target_arch = "wasm32")))]
impl ProviderFrame {
    pub(crate) fn new(step: ProviderStep) -> Self {
        Self {
            version: PacketVersion,
            step,
        }
    }
}

#[cfg(not(target_arch = "wasm32"))]
type OperationFuture = Pin<Box<dyn Future<Output = Result<ProviderReply, SdkError>> + Send>>;
#[cfg(target_arch = "wasm32")]
type OperationFuture = Pin<Box<dyn Future<Output = Result<ProviderReply, SdkError>>>>;

/// An independently driven provider invocation. The driver owns the provider future,
/// and hosts execute HTTP using the requests from each frame.
pub struct ProviderOperation {
    future: Option<OperationFuture>,
    cancellation: CancellationToken,
    transport: Shared<ExchangeTransport>,
}

impl ProviderOperation {
    /// Prepare the operation. The provider is first polled by `advance`.
    pub fn start(provider: ProviderRef, packet: ProviderCallPacket) -> Self {
        let cancellation = CancellationToken::new();
        let transport = Shared::new(ExchangeTransport::default());
        let options = packet
            .options
            .into_provider_options(cancellation.clone(), Some(transport.clone()));
        let future =
            Box::pin(async move { execute(provider.as_ref(), packet.call, &options).await });
        Self {
            future: Some(future),
            cancellation,
            transport,
        }
    }

    /// Advance after the replies for the preceding frame arrive. An invalid frame
    /// ends the operation. Futures awaiting anything other than this transport
    /// can only progress if they return within the current poll.
    pub fn advance(&mut self, replies: HttpExchangeReplies) -> Result<ProviderFrame, SdkError> {
        let step = self.advance_inner(replies.replies);
        if step.is_err() {
            self.finish();
        }
        step.map(|step| ProviderFrame {
            version: PacketVersion,
            step,
        })
    }

    fn advance_inner(&mut self, replies: Vec<HttpExchangeReply>) -> Result<ProviderStep, SdkError> {
        let future = self.future.as_mut().ok_or_else(invalid_sequence)?;
        self.transport.deliver_replies(replies)?;
        // Each frame drives only this future. Wakers saved by transport waiters
        // still notify combinators, such as FuturesUnordered, that poll their own children.
        let mut context = Context::from_waker(Waker::noop());
        match future.as_mut().poll(&mut context) {
            Poll::Ready(result) => {
                self.finish();
                Ok(ProviderStep::Complete {
                    reply: ProviderReplyPacket::new(result),
                })
            }
            Poll::Pending => {
                let requests = self.transport.take_requests();
                if requests.is_empty() {
                    return Err(SdkError::new(ErrorCode::UnsupportedOperation));
                }
                Ok(ProviderStep::Http { requests })
            }
        }
    }

    fn finish(&mut self) {
        self.cancellation.cancel();
        drop(self.future.take());
    }
}

impl Drop for ProviderOperation {
    fn drop(&mut self) {
        self.finish();
    }
}

fn invalid_sequence() -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

#[derive(Default)]
struct ExchangeTransport {
    registry: Mutex<Registry>,
}

#[derive(Default)]
struct Registry {
    last_id: u32,
    exchanges: BTreeMap<NonZeroU32, Exchange>,
}

struct Exchange {
    request: Option<TransportRequest>,
    max_response_bytes: NonZeroUsize,
    response: Option<Result<HttpResponse, SdkError>>,
    waker: Option<Waker>,
}

impl Exchange {
    fn is_awaiting_reply(&self) -> bool {
        self.request.is_none() && self.response.is_none()
    }
}

impl ExchangeTransport {
    fn enqueue(&self, request: &HttpRequest) -> Result<WaitExchange<'_>, SdkError> {
        let exchange = Exchange {
            request: Some(TransportRequest::from(request)),
            max_response_bytes: request.max_response_bytes(),
            response: None,
            waker: None,
        };
        let mut registry = self.registry.lock().expect("HTTP exchange lock poisoned");
        let id = registry
            .last_id
            .checked_add(1)
            .and_then(NonZeroU32::new)
            .ok_or_else(|| SdkError::new(ErrorCode::ProviderUnavailable))?;
        registry.last_id = id.get();
        registry.exchanges.insert(id, exchange);
        Ok(WaitExchange {
            transport: self,
            id,
        })
    }

    fn take_requests(&self) -> Vec<HttpExchangeRequest> {
        self.registry
            .lock()
            .expect("HTTP exchange lock poisoned")
            .exchanges
            .iter_mut()
            .filter_map(|(&id, exchange)| {
                exchange
                    .request
                    .take()
                    .map(|request| HttpExchangeRequest { id, request })
            })
            .collect()
    }

    fn deliver_replies(&self, replies: Vec<HttpExchangeReply>) -> Result<(), SdkError> {
        let mut registry = self.registry.lock().expect("HTTP exchange lock poisoned");
        if replies.len()
            != registry
                .exchanges
                .values()
                .filter(|exchange| exchange.is_awaiting_reply())
                .count()
        {
            return Err(invalid_sequence());
        }

        // Validate the entire batch before changing waiters or waking provider code.
        let mut validated = BTreeMap::new();
        for HttpExchangeReply { id, outcome } in replies {
            let exchange = registry
                .exchanges
                .get(&id)
                .filter(|exchange| exchange.is_awaiting_reply())
                .ok_or_else(invalid_sequence)?;
            let Entry::Vacant(entry) = validated.entry(id) else {
                return Err(invalid_sequence());
            };
            let response = match outcome {
                HttpExchangeOutcome::Response { response } => {
                    Ok(response.into_response(exchange.max_response_bytes)?)
                }
                HttpExchangeOutcome::Failure { error } => Err(error),
            };
            entry.insert(response);
        }

        let wakers: Vec<_> = validated
            .into_iter()
            .filter_map(|(id, response)| {
                let exchange = registry.exchanges.get_mut(&id).expect("validated reply ID");
                exchange.response = Some(response);
                exchange.waker.take()
            })
            .collect();
        drop(registry);
        for waker in wakers {
            waker.wake();
        }
        Ok(())
    }
}

struct WaitExchange<'a> {
    transport: &'a ExchangeTransport,
    id: NonZeroU32,
}

impl WaitExchange<'_> {
    fn poll(&self, context: &Context<'_>) -> Poll<Result<HttpResponse, SdkError>> {
        let waker = context.waker().clone();
        let mut registry = self
            .transport
            .registry
            .lock()
            .expect("HTTP exchange lock poisoned");
        let exchange = registry
            .exchanges
            .get_mut(&self.id)
            .expect("live exchange ID");
        if let Some(response) = exchange.response.take() {
            return Poll::Ready(response);
        }
        let old_waker = exchange.waker.replace(waker);
        drop(registry);
        drop(old_waker);
        Poll::Pending
    }
}

impl Drop for WaitExchange<'_> {
    fn drop(&mut self) {
        // Drop the exchange, including any child waker, outside the registry lock.
        let _retired = self
            .transport
            .registry
            .lock()
            .expect("HTTP exchange lock poisoned")
            .exchanges
            .remove(&self.id);
    }
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl HttpTransport for ExchangeTransport {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        cancellation
            .run_until_cancelled(async {
                let exchange = self.enqueue(&request)?;
                poll_fn(|context| exchange.poll(context)).await
            })
            .await
            .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use futures::{StreamExt, stream::FuturesUnordered};
    use http::{HeaderMap, Method, StatusCode};
    use openfood_provider::{FoodProvider, ProviderCapabilities, ProviderOptions};
    use serde_json::{from_slice, to_vec};
    use url::Url;

    use super::*;
    use crate::operation::{CallOptions, ProviderCall};

    #[derive(Default)]
    struct Fixture {
        observed: Mutex<Option<CancellationToken>>,
    }

    #[async_trait]
    impl FoodProvider for Fixture {
        fn id(&self) -> &str {
            "fixture"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                ..ProviderCapabilities::default()
            }
        }

        async fn get_by_id(
            &self,
            id: &str,
            options: &ProviderOptions,
        ) -> Result<Option<openfood_types::Food>, SdkError> {
            *self.observed.lock().unwrap() = Some(options.cancellation.clone());
            match id {
                "instant" => {}
                "pending" => std::future::pending::<()>().await,
                "concurrent" => {
                    let mut requests = [read("one", options), read("two", options)]
                        .into_iter()
                        .collect::<FuturesUnordered<_>>();
                    while let Some(result) = requests.next().await {
                        result?;
                    }
                    read("end", options).await?;
                }
                path => read(path, options).await?,
            }
            Ok(None)
        }
    }

    async fn read(path: &str, options: &ProviderOptions) -> Result<(), SdkError> {
        let request = HttpRequest::new(
            Method::GET,
            Url::parse(&format!("https://provider.example/{path}")).unwrap(),
        )?
        .with_max_response_bytes(NonZeroUsize::new(4).unwrap());
        let response = options
            .transport
            .as_ref()
            .unwrap()
            .send(request, &options.cancellation)
            .await?;
        assert_eq!(response.body(), path.as_bytes());
        Ok(())
    }

    fn start(fixture: Shared<Fixture>, id: &str) -> ProviderOperation {
        ProviderOperation::start(
            fixture,
            ProviderCallPacket::new(
                ProviderCall::Id {
                    external_id: id.into(),
                },
                CallOptions::default(),
            ),
        )
    }

    fn advance(
        operation: &mut ProviderOperation,
        replies: Vec<HttpExchangeReply>,
    ) -> Result<ProviderFrame, SdkError> {
        let packet = HttpExchangeReplies::new(replies);
        let frame = operation.advance(from_slice(&to_vec(&packet).unwrap()).unwrap())?;
        Ok(from_slice(&to_vec(&frame).unwrap()).unwrap())
    }

    fn requests(result: Result<ProviderFrame, SdkError>) -> Vec<HttpExchangeRequest> {
        let ProviderStep::Http { requests } = result.unwrap().step else {
            panic!("expected an HTTP frame");
        };
        requests
    }

    fn response(id: NonZeroU32, body: &[u8]) -> HttpExchangeReply {
        HttpExchangeReply {
            id,
            outcome: HttpExchangeOutcome::Response {
                response: TransportResponse::from(&HttpResponse::new(
                    StatusCode::OK,
                    HeaderMap::new(),
                    body.to_vec(),
                )),
            },
        }
    }

    fn final_reply(result: Result<ProviderFrame, SdkError>) -> Result<ProviderReply, SdkError> {
        let ProviderStep::Complete { reply } = result.unwrap().step else {
            panic!("expected a completed provider frame");
        };
        reply.into_result()
    }

    #[test]
    fn concurrent_requests_wake_child_futures_and_resume_sequential_work() {
        fn is_send<T: Send>() {}
        is_send::<ProviderOperation>();

        let fixture = Shared::new(Fixture::default());
        let mut operation = start(fixture.clone(), "concurrent");
        assert!(fixture.observed.lock().unwrap().is_none());
        let first = requests(advance(&mut operation, vec![]));
        assert_eq!(first.len(), 2);
        let mut replies = Vec::new();
        for HttpExchangeRequest { id, request } in first {
            let request = HttpRequest::try_from(request).unwrap();
            assert_eq!(request.url().host_str(), Some("provider.example"));
            assert_eq!(request.max_response_bytes().get(), 4);
            replies.push(response(id, &request.url().path().as_bytes()[1..]));
        }
        replies.reverse();
        let second = requests(advance(&mut operation, replies));
        let [HttpExchangeRequest { id, request }] = second.try_into().ok().unwrap();
        assert_eq!(id.get(), 3);
        assert_eq!(HttpRequest::try_from(request).unwrap().url().path(), "/end");
        assert!(matches!(
            final_reply(advance(&mut operation, vec![response(id, b"end")])),
            Ok(ProviderReply::Id { food: None })
        ));
        assert!(
            fixture
                .observed
                .lock()
                .unwrap()
                .as_ref()
                .unwrap()
                .is_cancelled()
        );
        assert_eq!(
            advance(&mut operation, vec![]).err(),
            Some(invalid_sequence())
        );
    }

    #[test]
    fn rejects_incomplete_duplicate_unknown_and_oversized_replies() {
        for case in ["incomplete", "duplicate", "unknown", "oversize"] {
            let mut operation = start(Shared::new(Fixture::default()), "concurrent");
            let first = requests(advance(&mut operation, vec![]));
            let first_id = first[0].id;
            let second_id = first[1].id;
            let packets = match case {
                "incomplete" => vec![response(first_id, b"one")],
                "duplicate" => vec![response(first_id, b"one"), response(first_id, b"one")],
                "unknown" => vec![
                    response(first_id, b"one"),
                    response(NonZeroU32::MAX, b"two"),
                ],
                _ => vec![
                    response(first_id, b"one"),
                    response(second_id, b"over limit"),
                ],
            };
            let error = advance(&mut operation, packets).err().unwrap();
            assert_eq!(
                error.code(),
                if case == "oversize" {
                    ErrorCode::Parse
                } else {
                    ErrorCode::InvalidRequest
                }
            );
            assert!(operation.cancellation.is_cancelled());
            assert!(
                operation
                    .transport
                    .registry
                    .lock()
                    .unwrap()
                    .exchanges
                    .is_empty()
            );
            assert_eq!(
                advance(&mut operation, vec![]).err(),
                Some(invalid_sequence())
            );
        }
    }

    #[test]
    fn drop_cancels_and_drains_pending_transport() {
        let fixture = Shared::new(Fixture::default());
        let provider = Shared::downgrade(&fixture);
        let mut operation = start(fixture.clone(), "concurrent");
        let transport = operation.transport.clone();
        assert_eq!(requests(advance(&mut operation, vec![])).len(), 2);
        let token = fixture.observed.lock().unwrap().take().unwrap();
        drop(fixture);
        assert_eq!(transport.registry.lock().unwrap().exchanges.len(), 2);
        assert!(!token.is_cancelled());
        drop(operation);
        assert!(token.is_cancelled());
        assert!(provider.upgrade().is_none());
        assert!(transport.registry.lock().unwrap().exchanges.is_empty());
    }

    #[test]
    fn distinguishes_immediate_provider_results_host_errors_and_unscheduled_waits() {
        let mut operation = start(Shared::new(Fixture::default()), "instant");
        assert!(matches!(
            final_reply(advance(&mut operation, vec![])),
            Ok(ProviderReply::Id { food: None })
        ));

        let mut operation = start(Shared::new(Fixture::default()), "pending");
        let error = advance(&mut operation, vec![]).err().unwrap();
        assert_eq!(error.code(), ErrorCode::UnsupportedOperation);
        assert!(operation.cancellation.is_cancelled());

        let mut operation = start(Shared::new(Fixture::default()), "one");
        let first = requests(advance(&mut operation, vec![]));
        let network = SdkError::new(ErrorCode::Network);
        let failure = HttpExchangeReply {
            id: first[0].id,
            outcome: HttpExchangeOutcome::Failure { error: network },
        };
        assert_eq!(
            final_reply(advance(&mut operation, vec![failure])).err(),
            Some(network)
        );

        let stale_reply = response(first[0].id, b"one");
        let mut operation = start(Shared::new(Fixture::default()), "instant");
        assert_eq!(
            advance(&mut operation, vec![stale_reply]).err(),
            Some(invalid_sequence())
        );
    }
}
