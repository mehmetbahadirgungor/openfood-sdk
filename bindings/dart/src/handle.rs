use openfood::SdkError;

#[cfg(not(target_arch = "wasm32"))]
mod platform {
    use super::SdkError;
    use std::sync::Arc;

    pub(crate) struct BridgeValue<T>(Arc<T>);

    impl<T> BridgeValue<T> {
        pub(crate) fn new(value: T) -> Result<Self, SdkError> {
            Ok(Self(Arc::new(value)))
        }

        pub(crate) fn get(&self) -> Result<Arc<T>, SdkError> {
            Ok(Arc::clone(&self.0))
        }
    }
}

#[cfg(target_arch = "wasm32")]
mod platform {
    use super::SdkError;
    use openfood::ErrorCode;
    use std::{
        any::Any,
        cell::RefCell,
        collections::HashMap,
        marker::PhantomData,
        rc::Rc,
        sync::atomic::{AtomicU32, Ordering},
    };

    static NEXT_ID: AtomicU32 = AtomicU32::new(0);

    thread_local! {
        static VALUES: RefCell<HashMap<u32, Rc<dyn Any>>> = RefCell::default();
    }

    // FRB's generated task closure requires Send, even when its WebAssembly future is local.
    // Pass only an opaque ID through that closure. The browser client and provider futures
    // stay on the originating Dart execution context and never cross to an FRB worker.
    pub(crate) struct BridgeValue<T> {
        id: u32,
        value: PhantomData<fn() -> T>,
    }

    impl<T: 'static> BridgeValue<T> {
        pub(crate) fn new(value: T) -> Result<Self, SdkError> {
            let id = NEXT_ID
                .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |id| id.checked_add(1))
                .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
            VALUES.with_borrow_mut(|values| values.insert(id, Rc::new(value)));
            Ok(Self {
                id,
                value: PhantomData,
            })
        }

        pub(crate) fn get(&self) -> Result<Rc<T>, SdkError> {
            VALUES
                .with_borrow(|values| values.get(&self.id).cloned())
                .and_then(|value| value.downcast().ok())
                .ok_or_else(|| SdkError::new(ErrorCode::ClientClosed))
        }
    }

    impl<T> Drop for BridgeValue<T> {
        fn drop(&mut self) {
            // Release outside the TLS map borrow. A dropped value can own other handles.
            let _removed = VALUES.try_with(|values| values.borrow_mut().remove(&self.id));
        }
    }
}

pub(crate) use platform::BridgeValue;
