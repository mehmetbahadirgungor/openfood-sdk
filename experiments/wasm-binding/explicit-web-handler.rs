// The stock FRB 2.13 worker pool discovers its script URL through eval.
// This fixture passes the URL resolved by its static browser bootstrap.
use flutter_rust_bridge::for_generated::{SimpleThreadPool, lazy_static, wasm_bindgen};
use wasm_bindgen::prelude::*;

#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = globalThis, js_name = openfoodRustWorkerUrl)]
    static SCRIPT_URL: JsValue;
}

thread_local! {
    static THREAD_POOL: SimpleThreadPool = {
        let script_url = SCRIPT_URL.as_string().expect("bootstrap supplied Rust script URL");
        let worker_preamble = format!("globalThis.openfoodRustWorkerUrl = {script_url:?};");
        SimpleThreadPool::new_raw(
            2,
            script_url,
            worker_preamble,
            "wasm_bindgen".to_owned(),
        ).expect("create FRB Web workers")
    };
}

lazy_static! {
    pub static ref FLUTTER_RUST_BRIDGE_HANDLER:
        flutter_rust_bridge::DefaultHandler<&'static std::thread::LocalKey<SimpleThreadPool>>
        = flutter_rust_bridge::DefaultHandler::new_simple(&THREAD_POOL);
}
