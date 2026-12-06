use std::{ptr, slice};

use openfood::{ErrorCode, SdkError};
use openfood_provider_wire::codec;

pub const SUCCESS: u32 = 0;
pub const FAILURE: u32 = 1;

/// Bytes owned by the caller and readable for the duration of the FFI call.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct ByteSpan {
    pub data: *const u8,
    pub length: usize,
}

impl ByteSpan {
    pub fn from_bytes(bytes: &[u8]) -> Self {
        Self {
            data: bytes.as_ptr(),
            length: bytes.len(),
        }
    }

    /// # Safety
    /// A nonempty buffer must be readable for `length` bytes throughout `'a`.
    pub unsafe fn bytes<'a>(self) -> Result<&'a [u8], SdkError> {
        if self.length == 0 {
            return Ok(&[]);
        }
        if self.data.is_null() || self.length > codec::MAX_PACKET_BYTES {
            return Err(invalid(()));
        }
        // SAFETY: caller owns the bounded byte slice and keeps it live during the call.
        Ok(unsafe { slice::from_raw_parts(self.data, self.length) })
    }
}

/// Owned reply. The caller returns this exact allocation using the ABI free function.
#[repr(C)]
pub struct Reply {
    data: *mut u8,
    length: usize,
    status: u32,
}

impl Reply {
    pub fn from_result(result: Result<Vec<u8>, SdkError>) -> Self {
        let (status, bytes) = match result {
            Ok(bytes) => (SUCCESS, bytes),
            Err(error) => (FAILURE, error_bytes(error)),
        };
        let length = bytes.len();
        let data = if length == 0 {
            ptr::null_mut()
        } else {
            Box::into_raw(bytes.into_boxed_slice()).cast()
        };
        Self {
            data,
            length,
            status,
        }
    }

    pub const fn empty_failure() -> Self {
        Self {
            data: ptr::null_mut(),
            length: 0,
            status: FAILURE,
        }
    }

    /// # Safety
    /// `self` must be an unmodified reply returned by this library, freed exactly once.
    pub unsafe fn free(self) {
        if !self.data.is_null() {
            // SAFETY: ownership of the original boxed slice transfers back once.
            drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(self.data, self.length)) });
        }
    }
}

pub fn error_bytes(error: SdkError) -> Vec<u8> {
    codec::encode(&error).unwrap_or_else(|_| br#"{"code":"parse"}"#.to_vec())
}

pub fn invalid(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}
pub fn unavailable() -> SdkError {
    SdkError::new(ErrorCode::ProviderUnavailable)
}

pub fn parse<T: serde::de::DeserializeOwned>(bytes: &[u8]) -> Result<T, SdkError> {
    serde_json::from_slice(bytes).map_err(invalid)
}
