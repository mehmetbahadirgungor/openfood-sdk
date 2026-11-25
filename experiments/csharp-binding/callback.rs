use std::{
    collections::{HashMap, hash_map::Entry},
    sync::{Arc, Mutex},
};

type Callback = extern "C" fn(usize, i32, &mut i32) -> i32;
type Release = extern "C" fn(usize);

struct Provider {
    context: usize,
    callback: Option<Callback>,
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
    callback: Option<Callback>,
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
    let Some(provider) = provider else { return 2 };
    let Some(callback) = provider.callback else {
        return 2;
    };
    callback(provider.context, query, output)
}

type StartAsync = extern "C" fn(usize, usize, i32);
type FinishAsync = extern "C" fn(usize, i32, i32);
type CancelAsync = extern "C" fn(usize);

pub struct Operation {
    provider: Arc<Provider>,
    context: usize,
    start: StartAsync,
    finish: FinishAsync,
    cancel: CancelAsync,
    finished: std::sync::atomic::AtomicBool,
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_async_create(
    client: &Client,
    id: u32,
    context: usize,
    start: StartAsync,
    finish: FinishAsync,
    cancel: CancelAsync,
) -> *mut Operation {
    let provider = client.0.lock().unwrap().get(&id).cloned();
    let Some(provider) = provider.filter(|provider| provider.callback.is_none()) else {
        return std::ptr::null_mut();
    };
    Box::into_raw(Box::new(Operation {
        provider,
        context,
        start,
        finish,
        cancel,
        finished: false.into(),
    }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn poc_async_destroy(op: *mut Operation) {
    drop(unsafe { Box::from_raw(op) });
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_async_begin(op: &Operation, query: i32) {
    (op.start)(op.context, op.provider.context, query);
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_async_cancel(op: &Operation) {
    (op.cancel)(op.context);
}

#[unsafe(no_mangle)]
pub extern "C" fn poc_async_complete(op: &Operation, status: i32, result: i32) {
    use std::sync::atomic::Ordering;
    if !op.finished.swap(true, Ordering::AcqRel) {
        (op.finish)(op.context, status, result);
    }
}
