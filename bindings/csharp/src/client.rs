use std::{path::Path, sync::Arc};

use openfood::{
    BarcodeRequest, BatchRequest, CancellationToken, ClientLifecycle, ErrorCode, Food,
    FoodIdentity, Gtin, IdRequest, InvalidRequestReason, Nutrition, NutritionError, OpenFoodClient,
    ProviderCapabilities, ProviderInfo, ProviderStatus, ResilienceConfig, SdkError, SearchPage,
    SearchRequest, Unit, UnitError,
};
use openfood_client_wire::{
    callback::{ForeignProvider, ForeignRanker},
    client_config,
    diagnostics::local_diagnostics,
    provider_config,
};
use openfood_provider_wire::codec;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::{abi::invalid, host::ManagedCallback};

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
pub(crate) enum Command {
    Lifecycle,
    Providers,
    Provider {
        id: String,
    },
    RegisterHost {
        id: String,
        capabilities: ProviderCapabilities,
        policy: Option<Value>,
    },
    RegisterNative {
        id: String,
        path: String,
        configuration: Value,
        policy: Option<Value>,
    },
    Remove {
        id: String,
    },
    Enable {
        id: String,
    },
    Disable {
        id: String,
    },
    Priority {
        id: String,
        priority: i32,
    },
    ClearCache,
    Normalize {
        food: Box<Food>,
    },
    Convert {
        amount: f64,
        source: Unit,
        target: Unit,
    },
    Calculate {
        nutrition: Nutrition,
        amount: f64,
        unit: Unit,
    },
}

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
pub(crate) enum Request {
    Search(SearchRequest),
    Barcode {
        barcode: String,
        #[serde(default)]
        options: openfood::QueryOptions,
    },
    Id(IdRequest),
    Batch(BatchRequest),
    Shutdown,
}

pub struct Client {
    inner: OpenFoodClient,
    resilience: ResilienceConfig,
}

pub struct Page(SearchPage);

pub(crate) struct Outcome {
    pub(crate) bytes: Vec<u8>,
    pub(crate) page: Option<Page>,
}

impl Outcome {
    fn value(value: &impl Serialize) -> Result<Self, SdkError> {
        Ok(Self {
            bytes: codec::encode(value)?,
            page: None,
        })
    }

    fn page(page: SearchPage) -> Result<Self, SdkError> {
        let data = page.result();
        let bytes = codec::encode(&Partial {
            data,
            is_partial: data.is_partial(),
        })?;
        let page = data.has_next_page().then_some(Page(page));
        Ok(Self { bytes, page })
    }
}

impl Page {
    pub(crate) async fn next(&self, token: &CancellationToken) -> Result<Outcome, SdkError> {
        match local_diagnostics(self.0.next_page(token)).await? {
            Some(page) => Outcome::page(page),
            None => Outcome::value(&None::<()>),
        }
    }
}

impl Client {
    pub(crate) fn new(
        configuration: &[u8],
        ranker: Option<ManagedCallback>,
    ) -> Result<Self, SdkError> {
        let configuration = (!configuration.is_empty())
            .then(|| std::str::from_utf8(configuration).map_err(invalid))
            .transpose()?;
        let config = client_config(configuration)?;
        let resilience = config.resilience;
        let inner = match ranker {
            Some(ranker) => OpenFoodClient::new_with_async_ranker(
                config,
                Arc::new(ForeignRanker(Arc::new(ranker))),
            )?,
            None => OpenFoodClient::new(config)?,
        };
        Ok(Self { inner, resilience })
    }

    fn validate_registration(&self, id: &str) -> Result<(), SdkError> {
        if matches!(
            self.inner.lifecycle(),
            ClientLifecycle::Closing | ClientLifecycle::Closed
        ) {
            return Err(SdkError::new(ErrorCode::ClientClosed));
        }
        FoodIdentity::validate_provider_id(id)
            .map_err(|_| SdkError::invalid_request(InvalidRequestReason::InvalidProviderId))?;
        if self.inner.get_provider(id).is_some() {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::DuplicateProvider,
            ));
        }
        Ok(())
    }

    pub(crate) fn command(
        &self,
        command: Command,
        callback: Option<ManagedCallback>,
    ) -> Result<Vec<u8>, SdkError> {
        match command {
            Command::Lifecycle => codec::encode(&match self.inner.lifecycle() {
                ClientLifecycle::Created => "created",
                ClientLifecycle::Active => "active",
                ClientLifecycle::Closing => "closing",
                ClientLifecycle::Closed => "closed",
            }),
            Command::Providers => codec::encode(
                &self
                    .inner
                    .providers()
                    .into_iter()
                    .map(info)
                    .collect::<Vec<_>>(),
            ),
            Command::Provider { id } => codec::encode(&self.inner.get_provider(&id).map(info)),
            Command::RegisterHost {
                id,
                capabilities,
                policy,
            } => {
                self.validate_registration(&id)?;
                let policy = policy
                    .as_ref()
                    .map(serde_json::to_string)
                    .transpose()
                    .map_err(invalid)?;
                let (config, limits) = provider_config(policy.as_deref(), self.resilience)?;
                let callback = Arc::new(callback.ok_or_else(|| invalid(()))?);
                self.inner.register_provider_with_config(
                    Arc::new(ForeignProvider {
                        id,
                        capabilities,
                        limits,
                        callback,
                    }),
                    config,
                )?;
                Ok(Vec::new())
            }
            Command::RegisterNative {
                id,
                path,
                configuration,
                policy,
            } => {
                self.validate_registration(&id)?;
                let policy = policy
                    .as_ref()
                    .map(serde_json::to_string)
                    .transpose()
                    .map_err(invalid)?;
                let (config, limits) = provider_config(policy.as_deref(), self.resilience)?;
                if limits.max_cache_ttl.is_some() || limits.quota.is_some() {
                    return Err(invalid(()));
                }
                let configuration = codec::encode(&configuration)?;
                // SAFETY: the application explicitly selected this trusted installed provider.
                let provider = unsafe {
                    openfood_provider_native::load_provider(Path::new(&path), &id, &configuration)
                }?;
                self.inner.register_provider_with_config(provider, config)?;
                Ok(Vec::new())
            }
            Command::Remove { id } => {
                self.inner.remove_provider(&id)?;
                Ok(Vec::new())
            }
            Command::Enable { id } => {
                self.inner.enable_provider(&id)?;
                Ok(Vec::new())
            }
            Command::Disable { id } => {
                self.inner.disable_provider(&id)?;
                Ok(Vec::new())
            }
            Command::Priority { id, priority } => {
                self.inner.set_provider_priority(&id, priority)?;
                Ok(Vec::new())
            }
            Command::ClearCache => {
                self.inner.clear_cache()?;
                Ok(Vec::new())
            }
            command @ (Command::Normalize { .. }
            | Command::Convert { .. }
            | Command::Calculate { .. }) => utility(command),
        }
    }

    pub(crate) async fn request(
        &self,
        request: Request,
        token: &CancellationToken,
    ) -> Result<Outcome, SdkError> {
        match request {
            Request::Search(request) => {
                Outcome::page(local_diagnostics(self.inner.search(request, token)).await?)
            }
            Request::Barcode { barcode, options } => {
                let request = BarcodeRequest {
                    gtin: Gtin::parse(&barcode).map_err(invalid)?,
                    options,
                };
                let data = local_diagnostics(self.inner.get_by_barcode(request, token)).await?;
                Outcome::value(&Partial {
                    data: &data,
                    is_partial: data.is_partial(),
                })
            }
            Request::Id(request) => {
                let data = local_diagnostics(self.inner.get_by_id(request, token)).await?;
                Outcome::value(&Partial {
                    data: &data,
                    is_partial: data.is_partial(),
                })
            }
            Request::Batch(request) => {
                let data = local_diagnostics(self.inner.get_batch(request, token)).await?;
                Outcome::value(&Partial {
                    data: &data,
                    is_partial: data.is_partial(),
                })
            }
            Request::Shutdown => {
                self.inner.close().await;
                Outcome::value(&())
            }
        }
    }
}

pub(crate) fn utility(command: Command) -> Result<Vec<u8>, SdkError> {
    match command {
        Command::Normalize { food } => codec::encode(&food),
        Command::Convert {
            amount,
            source,
            target,
        } => {
            let value = source
                .convert(amount, &target)
                .map_err(|error| match error {
                    UnitError::IncompatibleUnits { .. } => {
                        SdkError::new(ErrorCode::UnsupportedOperation)
                    }
                    _ => invalid(error),
                })?;
            codec::encode(&value)
        }
        Command::Calculate {
            nutrition,
            amount,
            unit,
        } => {
            let result = nutrition
                .calculate(amount, unit)
                .map_err(|error| match error {
                    NutritionError::NoCompatibleReference => {
                        SdkError::new(ErrorCode::UnsupportedOperation)
                    }
                    _ => invalid(error),
                })?;
            codec::encode(&result)
        }
        _ => Err(invalid(())),
    }
}

#[derive(Serialize)]
struct Partial<'a, T> {
    #[serde(flatten)]
    data: &'a T,
    is_partial: bool,
}

fn info(info: ProviderInfo) -> Value {
    let status = match info.status {
        ProviderStatus::Unknown => "unknown",
        ProviderStatus::Available => "available",
        ProviderStatus::Unavailable => "unavailable",
        ProviderStatus::RateLimited => "rate_limited",
    };
    json!({"id": info.id, "enabled": info.enabled, "priority": info.priority, "capabilities": info.capabilities, "status": status})
}
