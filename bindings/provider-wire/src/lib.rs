//! Structured messages shared by the SDK and independently compiled providers.

#![forbid(unsafe_code)]

use openfood_provider::{FoodProvider, ProviderCapabilities, ProviderLimits};
use serde::{Deserialize, Serialize};

pub mod codec;
pub mod driver;
pub mod host;
pub mod javascript;
pub mod operation;
pub mod transport;

/// Initial packet format for a provider boundary.
pub const VERSION: u16 = 1;

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(try_from = "u16", into = "u16")]
pub(crate) struct PacketVersion;

impl TryFrom<u16> for PacketVersion {
    type Error = &'static str;

    fn try_from(version: u16) -> Result<Self, Self::Error> {
        if version != VERSION {
            return Err("unsupported provider packet version");
        }
        Ok(Self)
    }
}

impl From<PacketVersion> for u16 {
    fn from(_: PacketVersion) -> Self {
        VERSION
    }
}

/// Registry metadata from one provider instance and its configured access scope.
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ProviderManifest {
    version: PacketVersion,
    pub id: String,
    pub capabilities: ProviderCapabilities,
    pub limits: ProviderLimits,
}

impl ProviderManifest {
    pub fn from_provider(provider: &dyn FoodProvider) -> Self {
        Self {
            version: PacketVersion,
            id: provider.id().to_owned(),
            capabilities: provider.capabilities(),
            limits: provider.limits(),
        }
    }
}

#[cfg(test)]
mod tests {
    use std::{num::NonZeroU32, time::Duration};

    use openfood_provider::RequestQuota;
    use serde_json::json;

    use super::*;

    struct Fixture;

    impl FoodProvider for Fixture {
        fn id(&self) -> &str {
            "fixture"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                ..ProviderCapabilities::default()
            }
        }

        fn limits(&self) -> ProviderLimits {
            ProviderLimits {
                max_cache_ttl: Some(Duration::from_secs(7)),
                endpoint_quotas: [(
                    String::from("runtime-scope").into(),
                    RequestQuota {
                        max_attempts: NonZeroU32::new(5).unwrap(),
                        window: Duration::from_secs(60),
                    },
                )]
                .into_iter()
                .collect(),
                shared_http: true,
                ..ProviderLimits::default()
            }
        }
    }

    #[test]
    fn rejects_incompatible_manifest_versions_and_preserves_source_requirements() {
        let manifest = ProviderManifest::from_provider(&Fixture);
        let mut packet = serde_json::to_value(&manifest).unwrap();
        let read: ProviderManifest = serde_json::from_value(packet.clone()).unwrap();
        assert_eq!(read.id, "fixture");
        assert_eq!(read.capabilities, Fixture.capabilities());
        assert_eq!(read.limits, Fixture.limits());
        packet["version"] = json!(VERSION + 1);
        assert!(serde_json::from_value::<ProviderManifest>(packet).is_err());
    }
}
