use std::{num::NonZeroU64, ptr, slice};

use openfood_provider_wire::ProviderManifest;
use openfood_types::{ErrorCode, SdkError};
use serde::{Deserialize, Serialize, de::DeserializeOwned};

pub(crate) use openfood_provider_wire::codec::{MAX_PACKET_BYTES, encode};
pub(crate) const SUCCESS: u32 = 0;
pub(crate) const FAILURE: u32 = 1;

#[repr(u32)]
#[derive(Clone, Copy)]
pub(crate) enum Command {
    Open = 1,
    Close = 2,
    Start = 3,
    Advance = 4,
    Cancel = 5,
    Identify = 6,
}

impl TryFrom<u32> for Command {
    type Error = SdkError;

    fn try_from(command: u32) -> Result<Self, Self::Error> {
        match command {
            1 => Ok(Self::Open),
            2 => Ok(Self::Close),
            3 => Ok(Self::Start),
            4 => Ok(Self::Advance),
            5 => Ok(Self::Cancel),
            6 => Ok(Self::Identify),
            _ => Err(SdkError::new(ErrorCode::UnsupportedOperation)),
        }
    }
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Opened {
    pub handle: NonZeroU64,
    pub manifest: ProviderManifest,
}

#[repr(C)]
pub struct Reply {
    data: *mut u8,
    len: usize,
    pub(crate) status: u32,
}

impl Reply {
    pub(crate) fn success(bytes: Vec<u8>) -> Self {
        Self::new(SUCCESS, bytes)
    }

    pub(crate) fn failure(error: SdkError) -> Self {
        Self::new(FAILURE, encode(&error).unwrap_or_default())
    }

    pub(crate) const fn empty_failure() -> Self {
        Self {
            data: ptr::null_mut(),
            len: 0,
            status: FAILURE,
        }
    }

    fn new(status: u32, bytes: Vec<u8>) -> Self {
        let len = bytes.len();
        let data = if len == 0 {
            ptr::null_mut()
        } else {
            Box::into_raw(bytes.into_boxed_slice()).cast()
        };
        Self { data, len, status }
    }

    /// # Safety
    /// The reply must be live and its allocation must match the ABI caller's library.
    pub(crate) unsafe fn bytes(&self) -> Result<&[u8], SdkError> {
        // SAFETY: ownership and the allocation's lifetime are the caller's ABI obligation.
        unsafe { packet(self.data, self.len) }
    }

    /// # Safety
    /// `self` must come from the current library and must be released exactly once.
    pub unsafe fn free(self) {
        if !self.data.is_null() {
            // SAFETY: the ABI caller returns an unmodified box allocation to its owner.
            drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(self.data, self.len)) });
        }
    }
}

/// # Safety
/// A nonempty packet must point to initialized readable memory for the full call.
pub(crate) unsafe fn packet<'a>(data: *const u8, len: usize) -> Result<&'a [u8], SdkError> {
    if len == 0 {
        return Ok(&[]);
    }
    if data.is_null() || len > MAX_PACKET_BYTES {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    // SAFETY: the caller supplies a live byte slice, and the bounded length fits isize.
    Ok(unsafe { slice::from_raw_parts(data, len) })
}

pub(crate) fn decode<T: DeserializeOwned>(input: &[u8]) -> Result<T, SdkError> {
    serde_json::from_slice(input).map_err(|_| SdkError::new(ErrorCode::Parse))
}
