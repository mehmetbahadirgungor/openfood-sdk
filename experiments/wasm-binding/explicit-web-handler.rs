// The stock FRB 2.13 worker pool discovers its script URL through eval.
// This fixture uses its explicit constructor and serves the bundle at the origin root.
use flutter_rust_bridge::for_generated::{SimpleThreadPool, lazy_static, wasm_bindgen};
use wasm_bindgen::prelude::*;

#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = location, js_name = origin)]
    static ORIGIN: JsValue;
}

thread_local! {
    static THREAD_POOL: SimpleThreadPool = {
        let origin = ORIGIN.as_string().expect("browser origin");
        SimpleThreadPool::new_raw(
            2,
            format!("{origin}/pkg/rust_lib_openfood_binding_poc.js"),
            String::new(),
            "wasm_bindgen".to_owned(),
        ).expect("create FRB Web workers")
    };
}

lazy_static! {
    pub static ref FLUTTER_RUST_BRIDGE_HANDLER:
        flutter_rust_bridge::DefaultHandler<&'static std::thread::LocalKey<SimpleThreadPool>>
        = flutter_rust_bridge::DefaultHandler::new_simple(&THREAD_POOL);
}
