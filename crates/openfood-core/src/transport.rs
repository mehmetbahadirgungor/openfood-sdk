//! One-attempt HTTPS transports for native hosts and browsers.

use std::future::Future;

use futures::future::{Either, select};
use openfood_provider::CancellationToken;
use openfood_types::{ErrorCode, SdkError};

#[cfg(target_arch = "wasm32")]
mod browser;
#[cfg(not(target_arch = "wasm32"))]
mod native;

#[cfg(target_arch = "wasm32")]
pub(crate) use browser::default_transport;
#[cfg(not(target_arch = "wasm32"))]
pub(crate) use native::default_transport;

async fn cancellable<T>(
    token: &CancellationToken,
    attempt: impl Future<Output = Result<T, SdkError>>,
) -> Result<T, SdkError> {
    let cancellation = token.cancelled();
    futures::pin_mut!(cancellation, attempt);
    match select(cancellation, attempt).await {
        Either::Left(_) => Err(SdkError::new(ErrorCode::Cancelled)),
        Either::Right((result, _)) => {
            if token.is_cancelled() {
                return Err(SdkError::new(ErrorCode::Cancelled));
            }
            result
        }
    }
}

struct BoundedBody {
    limit: usize,
    bytes: Vec<u8>,
}

impl BoundedBody {
    fn new(limit: usize) -> Self {
        Self {
            limit,
            bytes: Vec::new(),
        }
    }

    fn append(&mut self, length: usize, copy: impl FnOnce(&mut [u8])) -> Result<(), SdkError> {
        let start = self.bytes.len();
        let end = start
            .checked_add(length)
            .filter(|end| *end <= self.limit)
            .ok_or_else(body_limit_error)?;
        let capacity = self.bytes.capacity();
        if end > capacity {
            // Grow geometrically while keeping reserved capacity within the response cap.
            let next_capacity = capacity.saturating_mul(2).max(end).min(self.limit);
            self.bytes
                .try_reserve_exact(next_capacity - start)
                .map_err(|_| body_limit_error())?;
        }
        self.bytes.resize(end, 0);
        copy(&mut self.bytes[start..end]);
        Ok(())
    }

    fn into_bytes(self) -> Vec<u8> {
        self.bytes
    }
}

fn body_limit_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}

fn validate_method(method: &str) -> Result<(), SdkError> {
    // Tunneling and request reflection are outside the transport's retrieval contract.
    if ["CONNECT", "TRACE", "TRACK"]
        .iter()
        .any(|forbidden| method.eq_ignore_ascii_case(forbidden))
    {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn limits_total_bytes_before_copying_each_chunk() {
        let mut body = BoundedBody::new(10);
        for chunk in [b"abc", b"def", b"ghi"] {
            body.append(chunk.len(), |output| output.copy_from_slice(chunk))
                .unwrap();
        }
        body.append(1, |output| output[0] = b'j').unwrap();
        assert!(body.bytes.capacity() <= 10);
        for oversized in [1, usize::MAX] {
            assert_eq!(
                body.append(oversized, |_| panic!("oversized chunk was copied")),
                Err(body_limit_error())
            );
        }
        assert_eq!(body.into_bytes(), b"abcdefghij");
    }

    #[test]
    fn rejects_tunneling_and_request_reflection() {
        for forbidden in ["CONNECT", "trace", "TrAcK"] {
            assert_eq!(
                validate_method(forbidden),
                Err(SdkError::new(ErrorCode::InvalidRequest))
            );
        }
        assert_eq!(validate_method("GET"), Ok(()));
    }
}
