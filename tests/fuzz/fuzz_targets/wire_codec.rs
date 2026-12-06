#![no_main]

use std::num::NonZeroUsize;

use libfuzzer_sys::fuzz_target;
use openfood_client_wire::{client_config, provider_config};
use openfood_core::ResilienceConfig;
use openfood_provider::HttpRequest;
use openfood_provider_wire::{
    ProviderManifest,
    codec::encode,
    driver::HttpExchangeOutcome,
    operation::{ProviderCallPacket, ProviderReplyPacket},
    transport::{TransportRequest, TransportResponse},
};

fuzz_target!(|input: &[u8]| {
    if let Ok(text) = std::str::from_utf8(input) {
        let _ = client_config(Some(text));
        let _ = provider_config(Some(text), ResilienceConfig::default());
    }
    if let Ok(manifest) = serde_json::from_slice::<ProviderManifest>(input) {
        let _ = encode(&manifest);
    }
    if let Ok(call) = serde_json::from_slice::<ProviderCallPacket>(input) {
        let _ = encode(&call);
    }
    if let Ok(reply) = serde_json::from_slice::<ProviderReplyPacket>(input) {
        let _ = encode(&reply);
    }
    if let Ok(req) = serde_json::from_slice::<TransportRequest>(input) {
        let _ = HttpRequest::try_from(req);
    }
    if let Ok(resp) = serde_json::from_slice::<TransportResponse>(input) {
        let _ = resp.into_response(NonZeroUsize::new(65_536).unwrap());
    }
    let _ = serde_json::from_slice::<HttpExchangeOutcome>(input);
});
