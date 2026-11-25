{{flutter_js}}
{{flutter_build_config}}

const rustLoader = document.createElement('script');
rustLoader.src = 'pkg/rust_lib_openfood_binding_poc.js';
rustLoader.onerror = () => console.error('FAIL browser Flutter/WASM runtime: Rust loader failed');
rustLoader.onload = async () => {
  try {
    // wasm-bindgen's no-modules output declares a global lexical binding.
    // Publish it as a property for FRB's generated Dart JS interop.
    globalThis.wasm_bindgen = wasm_bindgen;
    await globalThis.wasm_bindgen('pkg/rust_lib_openfood_binding_poc_bg.wasm');
    await _flutter.loader.load();
  } catch (error) {
    console.error('FAIL browser Flutter/WASM runtime: ' + error);
  }
};
document.head.append(rustLoader);
