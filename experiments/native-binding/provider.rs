#[unsafe(no_mangle)]
pub extern "C" fn poc_abi_version() -> u32 {
    1
}

// Caller owns both buffers, which must be valid and non-overlapping.
// Only a C-compatible byte-buffer contract crosses the ABI.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn poc_search(
    query: *const u8,
    query_len: usize,
    output: *mut u8,
    output_capacity: usize,
) -> isize {
    let prefix = env!("POC_PROVIDER_PREFIX").as_bytes();
    if query.is_null() || output.is_null() || query_len > 4096 {
        return -1;
    }
    let Some(total) = prefix.len().checked_add(query_len) else {
        return -1;
    };
    if total > output_capacity {
        return -2;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(prefix.as_ptr(), output, prefix.len());
        std::ptr::copy_nonoverlapping(query, output.add(prefix.len()), query_len);
    }
    total as isize
}
