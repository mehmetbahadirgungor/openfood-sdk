use std::{num::NonZeroU64, path::Path, sync::Arc};

use libloading::Library;
use openfood_provider::ProviderRef;
use openfood_provider_wire::{
    ProviderManifest,
    driver::{HttpExchangeReplies, ProviderFrame},
    host::{ProviderModule, ProviderSession, into_provider},
    operation::ProviderCallPacket,
};
use openfood_types::{ErrorCode, SdkError};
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

/// Open a trusted native provider library with platform-appropriate loader flags.
///
/// # Safety
/// The caller must ensure `path` points to a trusted native library whose
/// initializers are safe to run in this process.
unsafe fn open_library(path: &Path) -> Result<Library, libloading::Error> {
    #[cfg(target_os = "android")]
    {
        // Android Bionic (API 24+) does not pin a DSO across dlclose() when Rust std
        // registers pthread_key_create TLS destructors; unmapping the library causes
        // SIGSEGV inside pthread_key_clean_all() on subsequent thread exit.
        // RTLD_NODELETE keeps the mapping resident while dlclose() still releases this
        // handle reference cleanly, protecting both official and custom providers.
        let flags = libc::RTLD_LAZY | libc::RTLD_LOCAL | libc::RTLD_NODELETE;
        // SAFETY: caller upholds trusted-library contract; flags match libloading::Library::new plus RTLD_NODELETE.
        unsafe { libloading::os::unix::Library::open(Some(path), flags) }.map(Library::from)
    }
    #[cfg(not(target_os = "android"))]
    {
        // SAFETY: caller upholds trusted-library contract.
        unsafe { Library::new(path) }
    }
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
        unsafe { open_library(path) }.map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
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
    Ok(into_provider(NativeProvider { handle, manifest }))
}

impl ProviderModule for NativeProvider {
    fn manifest(&self) -> &ProviderManifest {
        &self.manifest
    }

    fn start(&self, packet: ProviderCallPacket) -> Result<Box<dyn ProviderSession>, SdkError> {
        let library = &self.handle.library;
        let id = library
            .invoke(Command::Start, self.handle.id.get(), &encode(&packet)?)?
            .decode()?;
        let handle = Handle {
            id,
            release: Command::Cancel,
            library: library.clone(),
        };
        Ok(Box::new(NativeSession { handle }))
    }
}

struct NativeSession {
    handle: Handle,
}

impl ProviderSession for NativeSession {
    fn advance(&mut self, replies: HttpExchangeReplies) -> Result<ProviderFrame, SdkError> {
        self.handle
            .library
            .invoke(Command::Advance, self.handle.id.get(), &encode(&replies)?)?
            .decode()
    }
}

fn parse_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
