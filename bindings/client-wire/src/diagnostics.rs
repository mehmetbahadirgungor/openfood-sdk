use std::{future::Future, sync::OnceLock};

use tracing::{Dispatch, instrument::WithSubscriber};
use tracing_subscriber::{Layer, filter::filter_fn, fmt, prelude::*};

/// Scope local diagnostic output to the supplied future and the shared core's events.
pub fn local_diagnostics<F: Future>(future: F) -> impl Future<Output = F::Output> {
    static DISPATCH: OnceLock<Dispatch> = OnceLock::new();
    let dispatch = DISPATCH.get_or_init(|| {
        let output = fmt::layer()
            .with_ansi(false)
            .without_time()
            .with_target(false)
            .with_writer(writer())
            .with_filter(filter_fn(|metadata| {
                // Only the core's explicitly redacted diagnostic events are eligible.
                metadata.is_event() && metadata.target().starts_with("openfood_core::")
            }));
        Dispatch::new(tracing_subscriber::registry().with(output))
    });
    future.with_subscriber(dispatch.clone())
}

#[cfg(not(target_arch = "wasm32"))]
fn writer() -> impl for<'a> fmt::MakeWriter<'a> {
    std::io::stderr
}

#[cfg(target_arch = "wasm32")]
fn writer() -> impl for<'a> fmt::MakeWriter<'a> {
    browser::Console
}

#[cfg(target_arch = "wasm32")]
mod browser {
    use std::io::{self, Write};

    use js_sys::{Function, Reflect};
    use tracing::{Level, Metadata};
    use tracing_subscriber::fmt::MakeWriter;
    use wasm_bindgen::{JsCast, JsValue};

    pub(super) struct Console;

    pub(super) struct Entry {
        level: Level,
        bytes: Vec<u8>,
    }

    impl<'a> MakeWriter<'a> for Console {
        type Writer = Entry;

        fn make_writer(&'a self) -> Self::Writer {
            Entry {
                level: Level::DEBUG,
                bytes: Vec::new(),
            }
        }

        fn make_writer_for(&'a self, metadata: &Metadata<'_>) -> Self::Writer {
            Entry {
                level: *metadata.level(),
                bytes: Vec::new(),
            }
        }
    }

    impl Write for Entry {
        fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
            self.bytes.extend_from_slice(bytes);
            Ok(bytes.len())
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    impl Drop for Entry {
        fn drop(&mut self) {
            let method = match self.level {
                Level::ERROR => "error",
                Level::WARN => "warn",
                Level::INFO => "info",
                _ => "debug",
            };
            let message = String::from_utf8_lossy(&self.bytes);
            if message.is_empty() {
                return;
            }
            let Ok(console) = Reflect::get(&js_sys::global(), &JsValue::from_str("console")) else {
                return;
            };
            if let Ok(method) = Reflect::get(&console, &JsValue::from_str(method))
                && let Ok(method) = method.dyn_into::<Function>()
            {
                let _ = method.call1(&console, &JsValue::from_str(message.trim_end()));
            }
        }
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::{
        pin::pin,
        task::{Context, Poll, Waker},
    };

    use super::*;

    #[test]
    fn local_diagnostics_attaches_subscriber_and_completes_future() {
        let mut fut = pin!(local_diagnostics(async {
            tracing::warn!(target: "openfood_core::resilience", "redacted test event");
            tracing::info!(target: "other_crate::noise", "ignored event");
            42
        }));
        let mut cx = Context::from_waker(Waker::noop());
        assert_eq!(fut.as_mut().poll(&mut cx), Poll::Ready(42));
    }
}
