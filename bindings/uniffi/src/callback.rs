use std::sync::Arc;

use openfood::{CancellationToken, ErrorCode, SdkError, async_trait};
use openfood_client_wire::callback::HostPacketCallback;
use openfood_provider_wire::codec::MAX_PACKET_BYTES;

use crate::{BridgeError, Cancellation};

#[uniffi::export(with_foreign)]
#[async_trait]
pub trait HostCallback: Send + Sync {
    async fn call(
        &self,
        packet: String,
        cancellation: Arc<Cancellation>,
    ) -> Result<String, BridgeError>;
}

pub(crate) struct UniffiCallback(pub(crate) Arc<dyn HostCallback>);

#[async_trait]
impl HostPacketCallback for UniffiCallback {
    async fn call(
        &self,
        packet: String,
        cancellation: CancellationToken,
    ) -> Result<String, SdkError> {
        self.0
            .call(packet, Arc::new(Cancellation(cancellation)))
            .await
            .map_err(|BridgeError::Failure { payload }| {
                if payload.len() <= MAX_PACKET_BYTES
                    && let Ok(error) = serde_json::from_str(&payload)
                {
                    return error;
                }
                SdkError::new(ErrorCode::Parse)
            })
    }
}
