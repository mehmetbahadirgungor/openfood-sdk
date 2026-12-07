use std::sync::Arc;

use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, HttpTransportRef, async_trait,
};
use openfood_types::{ErrorCode, SdkError};
use reqwest::{Client, redirect, retry};
use rustls::{ClientConfig, RootCertStore, crypto::ring};

use super::{BoundedBody, body_limit_error, cancellable, validate_method};

/// HTTPS transport for calls made within a Tokio runtime with I/O enabled.
pub struct NativeHttpTransport {
    client: Client,
}

impl NativeHttpTransport {
    pub fn new() -> Result<Self, SdkError> {
        #[allow(unused_mut)]
        let mut roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
        #[cfg(openfood_internal_test_tls_roots)]
        if let Some(path) = std::env::var_os("OPENFOOD_INTERNAL_TEST_CA_DER") {
            let der = std::fs::read(path).map_err(|_| SdkError::new(ErrorCode::Network))?;
            roots
                .add(rustls::pki_types::CertificateDer::from(der))
                .map_err(|_| SdkError::new(ErrorCode::Network))?;
        }
        Self::with_root_certs(roots)
    }

    fn with_root_certs(roots: RootCertStore) -> Result<Self, SdkError> {
        // Use a client-local verifier, also on Android where no Java TLS context is available
        // to a standalone Rust caller.
        let tls = ClientConfig::builder_with_provider(Arc::new(ring::default_provider()))
            .with_safe_default_protocol_versions()
            .map_err(|_| SdkError::new(ErrorCode::Network))?
            .with_root_certificates(roots)
            .with_no_client_auth();
        let client = Client::builder()
            .tls_backend_preconfigured(tls)
            .https_only(true)
            .redirect(redirect::Policy::none())
            .retry(retry::never())
            .no_proxy()
            .referer(false)
            .connection_verbose(false)
            .build()
            .map_err(transport_error)?;
        Ok(Self { client })
    }

    async fn attempt(&self, request: HttpRequest) -> Result<HttpResponse, SdkError> {
        validate_method(request.method().as_str())?;
        tokio::runtime::Handle::try_current().map_err(|_| SdkError::new(ErrorCode::Network))?;
        let mut outgoing = self
            .client
            .request(request.method().clone(), request.url().clone())
            .headers(request.headers().clone());
        if let Some(body) = request.body() {
            outgoing = outgoing.body(body.to_vec());
        }
        let mut response = outgoing.send().await.map_err(transport_error)?;
        let limit = request.max_response_bytes().get();
        if request.method() != reqwest::Method::HEAD
            && response
                .content_length()
                .is_some_and(|length| length > limit as u64)
        {
            return Err(body_limit_error());
        }
        let mut body = BoundedBody::new(limit);
        while let Some(chunk) = response.chunk().await.map_err(transport_error)? {
            body.append(chunk.len(), |output| output.copy_from_slice(&chunk))?;
        }
        Ok(HttpResponse::new(
            response.status(),
            std::mem::take(response.headers_mut()),
            body.into_bytes(),
        ))
    }
}

#[async_trait]
impl HttpTransport for NativeHttpTransport {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        cancellable(cancellation, self.attempt(request)).await
    }
}

/// Build a client-local native transport.
pub fn default_transport() -> Result<HttpTransportRef, SdkError> {
    Ok(Arc::new(NativeHttpTransport::new()?))
}

fn transport_error(error: reqwest::Error) -> SdkError {
    let code = if error.is_timeout() {
        ErrorCode::Timeout
    } else if error.is_builder() {
        ErrorCode::InvalidRequest
    } else {
        ErrorCode::Network
    };
    SdkError::new(code)
}

#[cfg(test)]
mod tests {
    use std::{future::Future, num::NonZeroUsize, time::Duration};

    use futures::channel::oneshot;
    use rcgen::CertifiedKey;
    use reqwest::{
        Method, StatusCode, Url,
        header::{AUTHORIZATION, HeaderMap, HeaderValue},
    };
    use rustls::{ServerConfig, pki_types::PrivatePkcs8KeyDer};
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::{TcpListener, TcpStream},
        time::timeout,
    };
    use tokio_rustls::{TlsAcceptor, server::TlsStream};

    use super::*;

    const LOCAL_DEADLINE: Duration = Duration::from_secs(3);

    fn run_local(test: impl Future<Output = ()>) {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(async { timeout(LOCAL_DEADLINE, test).await.unwrap() });
    }

    async fn fixture() -> (TcpListener, TlsAcceptor, NativeHttpTransport, Url) {
        let CertifiedKey { cert, signing_key } =
            rcgen::generate_simple_self_signed(vec!["127.0.0.1".to_owned()]).unwrap();
        let private_key = PrivatePkcs8KeyDer::from(signing_key.serialize_der()).into();
        let configuration = ServerConfig::builder_with_provider(Arc::new(ring::default_provider()))
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(vec![cert.der().clone()], private_key)
            .unwrap();
        let mut roots = RootCertStore::empty();
        roots.add(cert.der().clone()).unwrap();
        let client = NativeHttpTransport::with_root_certs(roots).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let url = Url::parse(&format!("https://{address}/food?key=fixture-query")).unwrap();
        (
            listener,
            TlsAcceptor::from(Arc::new(configuration)),
            client,
            url,
        )
    }

    async fn accept(
        listener: &TcpListener,
        acceptor: &TlsAcceptor,
    ) -> (TlsStream<TcpStream>, String) {
        let (stream, _) = listener.accept().await.unwrap();
        let mut stream = acceptor.accept(stream).await.unwrap();
        let mut head = Vec::new();
        while !head.ends_with(b"\r\n\r\n") {
            assert!(head.len() < 4096);
            head.push(stream.read_u8().await.unwrap());
        }
        (stream, String::from_utf8(head).unwrap())
    }

    async fn respond(stream: &mut TlsStream<TcpStream>, response: &[u8]) {
        stream.write_all(response).await.unwrap();
        stream.shutdown().await.unwrap();
    }

    #[test]
    fn sends_one_attempt_without_a_redirect_or_ambient_credentials() {
        run_local(async {
            let (listener, acceptor, client, url) = fixture().await;
            let server = tokio::spawn(async move {
                let (mut first, request) = accept(&listener, &acceptor).await;
                assert!(request.starts_with("POST /food?key=fixture-query HTTP/1.1\r\n"));
                assert!(request.contains("authorization: fixture-auth\r\n"));
                assert!(!request.contains("referer:"));
                let mut body = [0; b"\"fixture-body\"".len()];
                first.read_exact(&mut body).await.unwrap();
                assert_eq!(&body, b"\"fixture-body\"");
                respond(
                    &mut first,
                    b"HTTP/1.1 307 Temporary Redirect\r\nLocation: /redirect-target\r\nSet-Cookie: fixture-cookie=private\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                )
                .await;
                let (mut second, request) = accept(&listener, &acceptor).await;
                assert!(request.starts_with("GET /second HTTP/1.1\r\n"));
                assert!(!request.contains("cookie:"));
                assert!(!request.contains("authorization:"));
                assert!(!request.contains("referer:"));
                respond(
                    &mut second,
                    b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}",
                )
                .await;
            });
            let auth =
                HeaderMap::from_iter([(AUTHORIZATION, HeaderValue::from_static("fixture-auth"))]);
            let first = HttpRequest::new(Method::POST, url.clone())
                .unwrap()
                .with_headers(auth)
                .with_json_body(&"fixture-body")
                .unwrap();
            let token = CancellationToken::new();
            let redirect = client.send(first, &token).await.unwrap();
            assert_eq!(redirect.status(), StatusCode::TEMPORARY_REDIRECT);
            assert_eq!(redirect.headers()["location"], "/redirect-target");
            let second = HttpRequest::new(Method::GET, url.join("/second").unwrap()).unwrap();
            assert_eq!(client.send(second, &token).await.unwrap().body(), b"{}");
            server.await.unwrap();
        });
    }

    #[test]
    fn rejects_untrusted_tls_and_sanitizes_the_network_error() {
        run_local(async {
            let (listener, acceptor, _, url) = fixture().await;
            let server = tokio::spawn(async move {
                let (stream, _) = listener.accept().await.unwrap();
                assert!(acceptor.accept(stream).await.is_err());
            });
            let client = NativeHttpTransport::new().unwrap();
            let request = HttpRequest::new(Method::GET, url).unwrap();
            let error = client
                .send(request, &CancellationToken::new())
                .await
                .unwrap_err();
            assert_eq!(error.code(), ErrorCode::Network);
            assert!(!format!("{error:?} {error}").contains("fixture-query"));
            server.await.unwrap();
        });
    }

    #[test]
    fn bounds_actual_tls_response_chunks_and_redacts_errors() {
        run_local(async {
            let (listener, acceptor, client, url) = fixture().await;
            let server = tokio::spawn(async move {
                let fixtures: &[&[u8]] = &[
                    b"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 2\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n2\r\n12\r\n3\r\n345\r\n0\r\n\r\n",
                    b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n2\r\n12\r\n4\r\n3456\r\n0\r\n\r\n",
                    b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\n123456",
                    b"HTTP/1.1 200 OK\r\nContent-Length: 999\r\nConnection: close\r\n\r\n",
                ];
                for response in fixtures {
                    let (mut stream, _) = accept(&listener, &acceptor).await;
                    respond(&mut stream, response).await;
                }
            });
            let request = HttpRequest::new(Method::GET, url.clone())
                .unwrap()
                .with_max_response_bytes(NonZeroUsize::new(5).unwrap());
            let token = CancellationToken::new();
            let bounded = client.send(request.clone(), &token).await.unwrap();
            assert_eq!(bounded.status(), StatusCode::TOO_MANY_REQUESTS);
            assert_eq!(bounded.headers()["retry-after"], "2");
            assert_eq!(bounded.body(), b"12345");
            for _ in 0..2 {
                let error = client.send(request.clone(), &token).await.unwrap_err();
                assert_eq!(error, body_limit_error());
                assert!(!format!("{error:?} {error}").contains("fixture-query"));
            }
            let head = HttpRequest::new(Method::HEAD, url)
                .unwrap()
                .with_max_response_bytes(NonZeroUsize::new(5).unwrap());
            let head_response = client.send(head, &token).await.unwrap();
            assert_eq!(head_response.status(), StatusCode::OK);
            assert!(head_response.body().is_empty());
            server.await.unwrap();
        });
    }

    #[test]
    fn closes_an_in_flight_tls_response_when_cancelled() {
        run_local(async {
            let (listener, acceptor, client, url) = fixture().await;
            let (body_started, started) = oneshot::channel();
            let server = tokio::spawn(async move {
                let (mut stream, _) = accept(&listener, &acceptor).await;
                stream
                    .write_all(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n12\r\n")
                    .await
                    .unwrap();
                stream.flush().await.unwrap();
                body_started.send(()).unwrap();
                let mut byte = [0];
                assert_ne!(stream.read(&mut byte).await.ok(), Some(1));
            });
            let token = CancellationToken::new();
            let request = HttpRequest::new(Method::GET, url).unwrap();
            let cancel = async {
                started.await.unwrap();
                token.cancel();
            };
            let (response, ()) = futures::join!(client.send(request, &token), cancel);
            assert_eq!(response.unwrap_err().code(), ErrorCode::Cancelled);
            server.await.unwrap();
        });
    }

    #[test]
    fn outside_runtime_and_pre_cancelled_requests_return_errors() {
        let client = default_transport().unwrap();
        let token = CancellationToken::new();
        let url = Url::parse("https://example.test/?key=fixture-query").unwrap();
        let request = HttpRequest::new(Method::GET, url).unwrap();
        let error = futures::executor::block_on(client.send(request.clone(), &token)).unwrap_err();
        assert_eq!(error.code(), ErrorCode::Network);
        assert!(!format!("{error:?} {error}").contains("fixture-query"));
        token.cancel();
        let cancelled = futures::executor::block_on(client.send(request, &token)).unwrap_err();
        assert_eq!(cancelled.code(), ErrorCode::Cancelled);
    }

    #[cfg(not(openfood_internal_test_tls_roots))]
    #[test]
    fn default_transport_rejects_untrusted_local_certificate() {
        run_local(async {
            let (listener, acceptor, _fixture_client, url) = fixture().await;
            let server = tokio::spawn(async move {
                let (_stream, _) = accept(&listener, &acceptor).await;
            });
            let default_client = default_transport().unwrap();
            let token = CancellationToken::new();
            let request = HttpRequest::new(Method::GET, url).unwrap();
            let error = default_client.send(request, &token).await.unwrap_err();
            assert_eq!(error.code(), ErrorCode::Network);
            let _ = server.await;
        });
    }
}
