use std::rc::Rc;

use http::{HeaderMap, HeaderName, HeaderValue, StatusCode};
use js_sys::{Array, Promise, Reflect, Uint8Array};
use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, HttpTransportRef, async_trait,
};
use openfood_types::{ErrorCode, SdkError};
use wasm_bindgen::{JsCast, JsValue};
use wasm_bindgen_futures::JsFuture;
use web_sys::{
    AbortController, Headers, ReadableStreamDefaultReader, ReferrerPolicy, Request, RequestCache,
    RequestCredentials, RequestInit, RequestMode, RequestRedirect, Response, ResponseType, Window,
    WorkerGlobalScope,
};

use super::{BoundedBody, cancellable, validate_method};

/// Fetch transport for browser windows and workers.
pub struct BrowserHttpTransport;

impl BrowserHttpTransport {
    async fn attempt(request: HttpRequest) -> Result<HttpResponse, SdkError> {
        validate_method(request.method().as_str())?;
        let mut abort = AbortOnDrop::new()?;
        let js_request = browser_request(&request, &abort)?;
        let response = JsFuture::from(fetch(&js_request)?)
            .await
            .map_err(|_| network_error())?
            .dyn_into::<Response>()
            .map_err(|_| network_error())?;
        // A manually blocked redirect is opaque to Fetch callers. The redirect target is untouched.
        if response.type_() == ResponseType::Opaqueredirect {
            return Err(SdkError::new(ErrorCode::UnsupportedOperation));
        }
        let status = StatusCode::from_u16(response.status()).map_err(|_| network_error())?;
        let headers = response_headers(&response.headers())?;
        let limit = request.max_response_bytes().get();
        if request.method() != http::Method::HEAD
            && headers
                .get(http::header::CONTENT_LENGTH)
                .and_then(|value| value.to_str().ok())
                .and_then(|value| value.trim().parse::<u64>().ok())
                .is_some_and(|length| length > limit as u64)
        {
            return Err(super::body_limit_error());
        }
        let mut body = BoundedBody::new(limit);
        if let Some(stream) = response.body() {
            let reader = ReadableStreamDefaultReader::new(&stream).map_err(|_| network_error())?;
            let done = JsValue::from_str("done");
            let value = JsValue::from_str("value");
            loop {
                let result = JsFuture::from(reader.read())
                    .await
                    .map_err(|_| network_error())?;
                let finished = Reflect::get(&result, &done)
                    .ok()
                    .and_then(|value| value.as_bool())
                    .ok_or_else(network_error)?;
                if finished {
                    reader.release_lock();
                    break;
                }
                let chunk = Reflect::get(&result, &value)
                    .and_then(JsCast::dyn_into::<Uint8Array>)
                    .map_err(|_| network_error())?;
                body.append(chunk.length() as usize, |output| chunk.copy_to(output))?;
            }
        }
        abort.completed = true;
        Ok(HttpResponse::new(status, headers, body.into_bytes()))
    }
}

#[async_trait(?Send)]
impl HttpTransport for BrowserHttpTransport {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        cancellable(cancellation, Self::attempt(request)).await
    }
}

/// Build a browser-local transport. Fetch is resolved when a request is sent.
pub fn default_transport() -> Result<HttpTransportRef, SdkError> {
    Ok(Rc::new(BrowserHttpTransport))
}

struct AbortOnDrop {
    controller: AbortController,
    completed: bool,
}

impl AbortOnDrop {
    fn new() -> Result<Self, SdkError> {
        let controller = AbortController::new().map_err(|_| network_error())?;
        Ok(Self {
            controller,
            completed: false,
        })
    }
}

impl Drop for AbortOnDrop {
    fn drop(&mut self) {
        if !self.completed {
            self.controller.abort();
        }
    }
}

fn browser_request(request: &HttpRequest, abort: &AbortOnDrop) -> Result<Request, SdkError> {
    let bad_request = |_| SdkError::new(ErrorCode::InvalidRequest);
    let headers = Headers::new().map_err(bad_request)?;
    for (name, value) in request.headers() {
        let value: String = value.as_bytes().iter().copied().map(char::from).collect();
        headers.append(name.as_str(), &value).map_err(bad_request)?;
    }
    let options = RequestInit::new();
    options.set_method(request.method().as_str());
    options.set_headers_headers(&headers);
    options.set_mode(RequestMode::Cors);
    options.set_cache(RequestCache::NoStore);
    options.set_credentials(RequestCredentials::Omit);
    options.set_redirect(RequestRedirect::Manual);
    options.set_referrer("");
    options.set_referrer_policy(ReferrerPolicy::NoReferrer);
    options.set_signal(Some(&abort.controller.signal()));
    if let Some(body) = request.body() {
        options.set_body_opt_u8_array(Some(&Uint8Array::from(body)));
    }
    Request::new_with_str_and_init(request.url().as_str(), &options).map_err(bad_request)
}

fn fetch(request: &Request) -> Result<Promise, SdkError> {
    let global = js_sys::global();
    if let Some(window) = global.dyn_ref::<Window>() {
        return Ok(window.fetch_with_request(request));
    }
    if let Some(worker) = global.dyn_ref::<WorkerGlobalScope>() {
        return Ok(worker.fetch_with_request(request));
    }
    Err(network_error())
}

fn response_headers(headers: &Headers) -> Result<HeaderMap, SdkError> {
    let mut result = HeaderMap::new();
    for entry in headers.entries() {
        let entry = entry
            .and_then(JsCast::dyn_into::<Array>)
            .map_err(|_| network_error())?;
        let name = entry.get(0).as_string().ok_or_else(network_error)?;
        let value = entry.get(1).as_string().ok_or_else(network_error)?;
        let name = HeaderName::from_bytes(name.as_bytes()).map_err(|_| network_error())?;
        let bytes = value
            .chars()
            .map(|character| u8::try_from(u32::from(character)))
            .collect::<Result<Vec<_>, _>>()
            .map_err(|_| network_error())?;
        let value = HeaderValue::from_bytes(&bytes).map_err(|_| network_error())?;
        result.append(name, value);
    }
    Ok(result)
}

fn network_error() -> SdkError {
    SdkError::new(ErrorCode::Network)
}

#[cfg(test)]
mod tests {
    use std::num::NonZeroUsize;

    use futures::poll;
    use http::Method;
    use wasm_bindgen::prelude::wasm_bindgen;
    use wasm_bindgen_test::{wasm_bindgen_test, wasm_bindgen_test_configure};

    use super::*;

    wasm_bindgen_test_configure!(run_in_browser);

    #[wasm_bindgen(inline_js = r#"
let originalFetch;
let aborts = 0;
export function installFetchFixture() {
  originalFetch = globalThis.fetch;
  aborts = 0;
  globalThis.fetch = async request => {
    if (request.credentials !== 'omit' || request.redirect !== 'manual'
        || request.mode !== 'cors' || request.referrerPolicy !== 'no-referrer'
        || request.referrer !== '' || request.cache !== 'no-store') {
      throw new Error('incorrect HTTPS fetch request options');
    }
    request.signal.addEventListener('abort', () => aborts++);
    switch (new URL(request.url).pathname) {
      case '/pending': return new Promise(() => {});
      case '/failure': throw new Error('fixture-private-reason');
      case '/redirect': {
        const response = new Response(null);
        Object.defineProperty(response, 'type', { value: 'opaqueredirect' });
        return response;
      }
      case '/head-large': {
        return new Response(null, { status: 200, headers: { 'Content-Length': '999999' } });
      }
      default: {
        const body = new ReadableStream({ start(controller) {
          controller.enqueue(Uint8Array.of(1, 2));
          controller.enqueue(Uint8Array.of(3, 4));
          controller.close();
        }});
        return new Response(body, { headers: { 'Retry-After': '2' } });
      }
    }
  };
}
export function restoreFetchFixture() { globalThis.fetch = originalFetch; }
export function abortCount() { return aborts; }
"#)]
    extern "C" {
        #[wasm_bindgen(js_name = installFetchFixture)]
        fn install();
        #[wasm_bindgen(js_name = restoreFetchFixture)]
        fn restore();
        #[wasm_bindgen(js_name = abortCount)]
        fn abort_count() -> u32;
    }

    struct RestoreFetch;

    impl Drop for RestoreFetch {
        fn drop(&mut self) {
            restore();
        }
    }

    fn request(path: &str, limit: usize) -> HttpRequest {
        HttpRequest::new(
            Method::GET,
            format!("https://example.test/{path}").parse().unwrap(),
        )
        .unwrap()
        .with_max_response_bytes(NonZeroUsize::new(limit).unwrap())
    }

    #[wasm_bindgen_test]
    async fn browser_fetch_streaming_and_abort() {
        install();
        let _restore = RestoreFetch;
        let transport = default_transport().unwrap();
        let token = CancellationToken::new();
        let response = transport.send(request("ok", 4), &token).await.unwrap();
        assert_eq!(response.body(), &[1, 2, 3, 4]);
        assert_eq!(response.headers()["retry-after"], "2");
        assert_eq!(abort_count(), 0);

        assert_eq!(
            transport
                .send(request("too-large", 3), &token)
                .await
                .unwrap_err()
                .code(),
            ErrorCode::Parse
        );
        assert_eq!(abort_count(), 1);

        let cancelled = CancellationToken::new();
        let mut pending = Box::pin(transport.send(request("pending", 4), &cancelled));
        assert!(poll!(&mut pending).is_pending());
        cancelled.cancel();
        assert_eq!(pending.await.unwrap_err().code(), ErrorCode::Cancelled);
        assert_eq!(abort_count(), 2);

        let mut dropped = Box::pin(transport.send(request("pending", 4), &token));
        assert!(poll!(&mut dropped).is_pending());
        drop(dropped);
        assert_eq!(abort_count(), 3);

        let failure = transport
            .send(request("failure", 4), &token)
            .await
            .unwrap_err();
        assert_eq!(failure.code(), ErrorCode::Network);
        assert!(!format!("{failure:?}").contains("fixture-private-reason"));
        assert_eq!(
            transport
                .send(request("redirect", 4), &token)
                .await
                .unwrap_err()
                .code(),
            ErrorCode::UnsupportedOperation
        );
        let head = HttpRequest::new(
            Method::HEAD,
            "https://example.test/head-large".parse().unwrap(),
        )
        .unwrap()
        .with_max_response_bytes(NonZeroUsize::new(4).unwrap());
        let head_res = transport.send(head, &token).await.unwrap();
        assert_eq!(head_res.status(), StatusCode::OK);
        assert!(head_res.body().is_empty());
    }
}
