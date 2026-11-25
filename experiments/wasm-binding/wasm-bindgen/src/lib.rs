use std::{
    cell::RefCell,
    collections::{HashMap, hash_map::Entry},
};

use js_sys::{Function, Promise};
use wasm_bindgen::{JsCast, prelude::*};
use wasm_bindgen_futures::JsFuture;

#[wasm_bindgen]
#[derive(Default)]
pub struct Client {
    providers: RefCell<HashMap<String, Function>>,
}

#[wasm_bindgen]
impl Client {
    #[wasm_bindgen(constructor)]
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register(&self, id: String, provider: Function) -> bool {
        if let Entry::Vacant(entry) = self.providers.borrow_mut().entry(id) {
            entry.insert(provider);
            return true;
        }
        false
    }

    pub fn remove(&self, id: &str) -> bool {
        self.providers.borrow_mut().remove(id).is_some()
    }

    pub async fn search(
        &self,
        id: String,
        query: String,
        signal: JsValue,
    ) -> Result<String, JsValue> {
        let callback = self
            .providers
            .borrow()
            .get(&id)
            .cloned()
            .ok_or_else(|| js_sys::RangeError::new("unknown provider"))?;
        let result = callback.call2(&JsValue::UNDEFINED, &JsValue::from_str(&query), &signal)?;
        let promise = result
            .dyn_into::<Promise>()
            .map_err(|_| js_sys::TypeError::new("provider must return a Promise"))?;
        JsFuture::from(promise)
            .await?
            .as_string()
            .ok_or_else(|| js_sys::TypeError::new("provider must return a string").into())
    }
}
