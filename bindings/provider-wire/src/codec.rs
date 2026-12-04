//! Shared packet size limit for native and WebAssembly boundaries.

use std::io;

use openfood_types::{ErrorCode, SdkError};
use serde::Serialize;

pub const MAX_PACKET_BYTES: usize = 64 * 1024 * 1024;

/// Serialize a packet without growing its buffer past the frame limit.
pub fn encode(value: &impl Serialize) -> Result<Vec<u8>, SdkError> {
    struct Bounded(Vec<u8>);

    impl io::Write for Bounded {
        fn write(&mut self, chunk: &[u8]) -> io::Result<usize> {
            if chunk.len() > MAX_PACKET_BYTES.saturating_sub(self.0.len()) {
                return Err(io::Error::other("provider packet is too large"));
            }
            self.0.extend_from_slice(chunk);
            Ok(chunk.len())
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    let mut bytes = Bounded(Vec::new());
    serde_json::to_writer(&mut bytes, value).map_err(|_| SdkError::new(ErrorCode::Parse))?;
    Ok(bytes.0)
}
