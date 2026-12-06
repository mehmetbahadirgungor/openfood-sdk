use std::{future::Future, io, sync::OnceLock};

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
            .with_writer(io::stderr)
            .with_filter(filter_fn(|metadata| {
                // Only the core's explicitly redacted diagnostic events are eligible.
                metadata.is_event() && metadata.target().starts_with("openfood_core::")
            }));
        Dispatch::new(tracing_subscriber::registry().with(output))
    });
    future.with_subscriber(dispatch.clone())
}
