// Linked only into the Wasm browser coverage fixtures, outside the Cargo packages.
#[unsafe(no_mangle)]
pub extern "C" fn openfood_wasm_coverage() -> u64 {
    let mut profile = Vec::new();
    // The browser calls once after the tests have stopped making provider requests.
    unsafe { minicov::capture_coverage(&mut profile).expect("capture Wasm coverage") };
    let length = profile.len() as u64;
    let address = Box::into_raw(profile.into_boxed_slice()).cast::<u8>() as u32 as u64;
    // Keep the allocation alive until JavaScript copies it out of the fixture instance.
    (length << 32) | address
}
