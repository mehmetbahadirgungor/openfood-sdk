use js_sys::{Function, Reflect, global};
use openfood::{ErrorCode, ProviderRef, SdkError};
use openfood_provider_wire::{
    ProviderManifest,
    codec::{self, MAX_PACKET_BYTES},
    driver::{HttpExchangeReplies, ProviderFrame},
    host::{ProviderModule, ProviderSession, into_provider},
    operation::ProviderCallPacket,
};
use serde::{Serialize, de::DeserializeOwned};
use wasm_bindgen::{JsCast, JsValue};

pub(crate) fn load_provider(id: &str, configuration: &str) -> Result<ProviderRef, SdkError> {
    let registry = Reflect::get(&global(), &JsValue::from_str("openfoodDartProviderModules"))
        .map_err(js_error)?;
    if registry.is_null() || registry.is_undefined() {
        return Err(SdkError::new(ErrorCode::ProviderUnavailable));
    }
    let open = method(&registry, "get")?
        .call1(&registry, &JsValue::from_str(id))
        .map_err(js_error)?
        .dyn_into::<Function>()
        .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
    let instance = Guest(
        open.call1(&JsValue::UNDEFINED, &JsValue::from_str(configuration))
            .map_err(js_error)?,
    );
    let manifest = decode(instance.call("manifest", None)?)?;
    let module = BrowserProvider { instance, manifest };
    if module.manifest.id != id {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    Ok(into_provider(module))
}

struct Guest(JsValue);

impl Guest {
    fn call(&self, name: &str, argument: Option<&str>) -> Result<JsValue, SdkError> {
        let function = method(&self.0, name)?;
        match argument {
            Some(argument) => function.call1(&self.0, &JsValue::from_str(argument)),
            None => function.call0(&self.0),
        }
        .map_err(js_error)
    }
}

impl Drop for Guest {
    fn drop(&mut self) {
        let _ = self.call("free", None);
    }
}

struct BrowserProvider {
    instance: Guest,
    manifest: ProviderManifest,
}

impl ProviderModule for BrowserProvider {
    fn manifest(&self) -> &ProviderManifest {
        &self.manifest
    }

    fn start(&self, packet: ProviderCallPacket) -> Result<Box<dyn ProviderSession>, SdkError> {
        let session = Guest(self.instance.call("start", Some(&encode(&packet)?))?);
        Ok(Box::new(BrowserSession(session)))
    }
}

struct BrowserSession(Guest);

impl ProviderSession for BrowserSession {
    fn advance(&mut self, replies: HttpExchangeReplies) -> Result<ProviderFrame, SdkError> {
        decode(self.0.call("advance", Some(&encode(&replies)?))?)
    }
}

fn method(object: &JsValue, name: &str) -> Result<Function, SdkError> {
    Reflect::get(object, &JsValue::from_str(name))
        .map_err(js_error)?
        .dyn_into()
        .map_err(|_| SdkError::new(ErrorCode::UnsupportedOperation))
}

fn encode(value: &impl Serialize) -> Result<String, SdkError> {
    String::from_utf8(codec::encode(value)?).map_err(|_| SdkError::new(ErrorCode::Parse))
}

fn decode<T: DeserializeOwned>(value: JsValue) -> Result<T, SdkError> {
    value
        .as_string()
        .filter(|text| text.len() <= MAX_PACKET_BYTES)
        .and_then(|text| serde_json::from_str(&text).ok())
        .ok_or_else(|| SdkError::new(ErrorCode::Parse))
}

fn js_error(value: JsValue) -> SdkError {
    // Only typed errors are exposed. Guest exceptions can carry input values.
    decode(value).unwrap_or_else(|_| SdkError::new(ErrorCode::Parse))
}
