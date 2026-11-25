use std::{
    collections::{HashMap, hash_map::Entry},
    sync::{Arc, Mutex},
};

type Callback = extern "C" fn(usize, i32, &mut i32) -> i32;
type Release = extern "C" fn(usize);

struct Provider {
    context: usize,
    callback: Callback,
    release: Release,
}

impl Drop for Provider {
    fn drop(&mut self) {
        (self.release)(self.context);
    }
}

#[derive(Default)]
pub struct Client(Mutex<HashMap<u32, Arc<Provider>>>);

// The caller retains the client pointer for all calls and releases it exactly once.
#[unsafe(no_mangle)]
pub extern "C" fn poc_create() -> *mut Client {
    Box::into_raw(Box::new(Client::default()))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn poc_destroy(client: *mut Client) {
    drop(unsafe { Box::from_raw(client) });
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_register(
    client: &Client,
    id: u32,
    context: usize,
    callback: Callback,
    release: Release,
) -> i32 {
    if let Entry::Vacant(entry) = client.0.lock().unwrap().entry(id) {
        entry.insert(Arc::new(Provider {
            context,
            callback,
            release,
        }));
        return 1;
    }
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_remove(client: &Client, id: u32) -> i32 {
    let provider = client.0.lock().unwrap().remove(&id);
    i32::from(provider.is_some())
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_search(client: &Client, id: u32, query: i32, output: &mut i32) -> i32 {
    let provider = client.0.lock().unwrap().get(&id).cloned();
    match provider {
        Some(provider) => (provider.callback)(provider.context, query, output),
        None => 2,
    }
}
