use std::{num::NonZeroU64, path::Path, sync::Arc};

use futures::{StreamExt, stream::FuturesUnordered};
use libloading::Library;
use openfood_provider::{
    FoodProvider, HttpRequest, ProviderBarcodeResult, ProviderCapabilities, ProviderCursor,
    ProviderLimits, ProviderOptions, ProviderRef, ProviderSearchPage, ProviderSearchRequest,
    async_trait,
};
use openfood_provider_wire::{
    ProviderManifest,
    driver::{
        HttpExchangeOutcome, HttpExchangeReplies, HttpExchangeReply, ProviderFrame, ProviderStep,
    },
    operation::{CallOptions, ProviderCall, ProviderCallPacket, ProviderReply},
    transport::TransportResponse,
};
use openfood_types::{BatchItem, ErrorCode, Food, Gtin, SdkError};
use serde::{Deserialize, de::DeserializeOwned};

use crate::abi::{Command, FAILURE, MAX_PACKET_BYTES, Opened, Reply, SUCCESS, decode, encode};

type Call = unsafe extern "C" fn(u32, u64, *const u8, usize) -> Reply;
type Free = unsafe extern "C" fn(Reply);

struct Loaded {
    call: Call,
    free: Free,
    _library: Library,
}

impl Loaded {
    fn invoke(
        &self,
        command: Command,
        handle: u64,
        bytes: &[u8],
    ) -> Result<OwnedReply<'_>, SdkError> {
        if bytes.len() > MAX_PACKET_BYTES {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        // SAFETY: the verified ABI library receives a live readonly slice for this call only.
        let reply = unsafe { (self.call)(command as u32, handle, bytes.as_ptr(), bytes.len()) };
        let reply = OwnedReply {
            library: self,
            value: Some(reply),
        };
        match reply.value.as_ref().expect("reply is owned").status {
            SUCCESS => Ok(reply),
            FAILURE => Err(decode::<SdkError>(reply.bytes()?)?),
            _ => Err(parse_error()),
        }
    }
}

struct OwnedReply<'a> {
    library: &'a Loaded,
    value: Option<Reply>,
}

impl OwnedReply<'_> {
    fn bytes(&self) -> Result<&[u8], SdkError> {
        // SAFETY: this guard keeps the allocation live and retains the originating library.
        unsafe { self.value.as_ref().expect("reply is owned").bytes() }
    }

    fn decode<T: DeserializeOwned>(&self) -> Result<T, SdkError> {
        decode(self.bytes()?)
    }
}

impl Drop for OwnedReply<'_> {
    fn drop(&mut self) {
        if let Some(reply) = self.value.take() {
            // SAFETY: this reply came from the same still-loaded library and is freed once.
            unsafe { (self.library.free)(reply) };
        }
    }
}

struct Handle {
    library: Arc<Loaded>,
    id: NonZeroU64,
    release: Command,
}

impl Drop for Handle {
    fn drop(&mut self) {
        let _ = self.library.invoke(self.release, self.id.get(), &[]);
    }
}

struct NativeProvider {
    handle: Handle,
    manifest: ProviderManifest,
}

#[derive(Deserialize)]
struct OpenedHandle {
    handle: NonZeroU64,
}

/// Open an independently built provider by absolute path and verify its declared identity.
///
/// # Safety
/// The file must be a trusted native library that implements the SDK's version-one provider ABI.
/// As with any native dependency, loading it executes its initializers within this process.
pub unsafe fn load_provider(
    path: &Path,
    expected_id: &str,
    config: &[u8],
) -> Result<ProviderRef, SdkError> {
    if !path.is_absolute() {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    // SAFETY: the caller is responsible for choosing a trusted provider library.
    let library =
        unsafe { Library::new(path) }.map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
    let incompatible = |_| SdkError::new(ErrorCode::UnsupportedOperation);
    // SAFETY: the trusted ABI library exports these versioned signatures on supported targets.
    let call =
        *unsafe { library.get::<Call>(b"openfood_provider_v1_call\0") }.map_err(incompatible)?;
    // SAFETY: this release function pairs with the versioned call symbol from the same library.
    let free =
        *unsafe { library.get::<Free>(b"openfood_provider_v1_free\0") }.map_err(incompatible)?;
    let library = Arc::new(Loaded {
        call,
        free,
        _library: library,
    });
    let identity: String = library.invoke(Command::Identify, 0, &[])?.decode()?;
    if identity != expected_id {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    let reply = library.invoke(Command::Open, 0, config)?;
    let OpenedHandle { handle: id } = reply.decode()?;
    // Guard the open handle before decoding the versioned manifest.
    let handle = Handle {
        id,
        release: Command::Close,
        library: library.clone(),
    };
    let Opened { manifest, .. } = reply.decode()?;
    if manifest.id != expected_id {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    Ok(Arc::new(NativeProvider { handle, manifest }))
}

impl NativeProvider {
    async fn dispatch(
        &self,
        call: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        options
            .cancellation
            .run_until_cancelled(self.drive(call, options))
            .await
            .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?
    }

    async fn drive(
        &self,
        call: ProviderCall,
        options: &ProviderOptions,
    ) -> Result<ProviderReply, SdkError> {
        let library = &self.handle.library;
        let request = encode(&ProviderCallPacket::new(call, CallOptions::from(options)))?;
        let id = library
            .invoke(Command::Start, self.handle.id.get(), &request)?
            .decode()?;
        let operation = Handle {
            id,
            release: Command::Cancel,
            library: library.clone(),
        };
        let mut replies = HttpExchangeReplies::new(Vec::new());
        let mut last_exchange = 0;
        loop {
            let frame: ProviderFrame = library
                .invoke(Command::Advance, operation.id.get(), &encode(&replies)?)?
                .decode()?;
            let requests = match frame.step {
                ProviderStep::Http { requests } => requests,
                ProviderStep::Complete { reply } => return reply.into_result(),
            };
            if requests.is_empty() {
                return Err(parse_error());
            }
            let mut ids = std::collections::BTreeSet::new();
            if requests
                .iter()
                .any(|exchange| exchange.id.get() <= last_exchange || !ids.insert(exchange.id))
            {
                return Err(parse_error());
            }
            last_exchange = ids.last().expect("HTTP frame is nonempty").get();
            let transport = options
                .transport
                .as_ref()
                .ok_or_else(|| SdkError::new(ErrorCode::UnsupportedOperation))?;
            let exchanges = requests
                .into_iter()
                .map(|exchange| async move {
                    let outcome = match HttpRequest::try_from(exchange.request) {
                        Ok(request) => match transport.send(request, &options.cancellation).await {
                            Ok(response) => HttpExchangeOutcome::Response {
                                response: TransportResponse::from(&response),
                            },
                            Err(error) => HttpExchangeOutcome::Failure { error },
                        },
                        Err(error) => HttpExchangeOutcome::Failure { error },
                    };
                    HttpExchangeReply {
                        id: exchange.id,
                        outcome,
                    }
                })
                .collect::<FuturesUnordered<_>>();
            replies = HttpExchangeReplies::new(exchanges.collect().await);
        }
    }
}

#[async_trait]
impl FoodProvider for NativeProvider {
    fn id(&self) -> &str {
        &self.manifest.id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.manifest.capabilities
    }

    fn limits(&self) -> ProviderLimits {
        self.manifest.limits.clone()
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let reply = self
            .dispatch(
                ProviderCall::Search {
                    query: request.query.clone(),
                    page_size: request.page_size,
                    cursor: request
                        .cursor
                        .as_ref()
                        .map(|cursor| cursor.as_str().to_owned()),
                    filters: request.filters.clone(),
                },
                options,
            )
            .await?;
        if let ProviderReply::Search {
            foods,
            total_count,
            next_cursor,
            partial_error,
        } = reply
        {
            return Ok(ProviderSearchPage {
                foods,
                total_count,
                next_cursor: next_cursor.map(ProviderCursor::new),
                partial_error,
            });
        }
        Err(parse_error())
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let reply = self
            .dispatch(ProviderCall::Barcode { gtin: gtin.clone() }, options)
            .await?;
        if let ProviderReply::Barcode {
            foods,
            partial_error,
        } = reply
        {
            return Ok(ProviderBarcodeResult {
                foods,
                partial_error,
            });
        }
        Err(parse_error())
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let reply = self
            .dispatch(
                ProviderCall::Id {
                    external_id: external_id.to_owned(),
                },
                options,
            )
            .await?;
        if let ProviderReply::Id { food } = reply {
            return Ok(food.map(|food| *food));
        }
        Err(parse_error())
    }

    async fn get_batch(
        &self,
        external_ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        let reply = self
            .dispatch(
                ProviderCall::Batch {
                    external_ids: external_ids.to_vec(),
                },
                options,
            )
            .await?;
        if let ProviderReply::Batch { items } = reply {
            return Ok(items);
        }
        Err(parse_error())
    }
}

fn parse_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
