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
        let mut body = BoundedBody::new(request.max_response_bytes().get());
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
