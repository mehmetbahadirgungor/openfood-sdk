use openfood::{CancellationToken, ErrorCode, SdkError, async_trait, provider::ProviderPlatform};

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
pub(crate) trait HostCallback: ProviderPlatform {
    async fn invoke(
        &self,
        request: String,
        cancellation: &CancellationToken,
    ) -> Result<String, SdkError>;
}

pub(crate) fn parse_error(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
