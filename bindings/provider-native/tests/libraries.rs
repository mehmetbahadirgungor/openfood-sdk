#![cfg(not(target_arch = "wasm32"))]

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
};

use futures::{channel::oneshot, executor::block_on, future::pending, join};
use openfood::{
    BarcodeRequest, BatchItemOutcome, BatchRequest, CancellationToken, ClientConfig, DataProfile,
    ErrorCode, Gtin, IdRequest, OpenFoodClient, QueryOptions, SdkError, async_trait,
    provider::{HttpRequest, HttpResponse, HttpTransport, ProviderRef},
};
use openfood_provider_native::load_provider;

const PRODUCT: &str = include_str!("../../../tests/fixtures/off/product.json");
const FOUNDATION: &str = include_str!("../../../tests/fixtures/usda/foundation-detail.json");
const BATCH: &str = include_str!("../../../tests/fixtures/usda/batch.json");
const OFF_CONFIG: &[u8] = br#"{"user_agent":"OpenFood Fixture/0.1 (contact@example.invalid)", "endpoints":{"product_base":"https://products.example","search_base":"https://search.example"}}"#;
const USDA_CONFIG: &[u8] = br#"{"access":"proxy","base_url":"https://produce.example/fdc/v1"}"#;

fn library(variable: &str) -> PathBuf {
    std::env::var_os(variable)
        .expect("set the absolute fixture library path")
        .into()
}

fn official_providers() -> [ProviderRef; 2] {
    let off = library("OPENFOOD_OFF_LIBRARY");
    let usda = library("OPENFOOD_USDA_LIBRARY");
    // SAFETY: the test runner builds these two SDK-owned fixtures in this workspace.
    unsafe {
        [
            load_provider(&off, "off", OFF_CONFIG).unwrap(),
            load_provider(&usda, "usda", USDA_CONFIG).unwrap(),
        ]
    }
}

#[test]
#[ignore = "requires the independently compiled USDA library"]
fn challenges_provider_identity_before_sending_configuration() {
    let path = library("OPENFOOD_USDA_LIBRARY");
    let config = br#"{"access":"api_key","api_key":""}"#;
    // SAFETY: the independent library was built from this workspace by the fixture script.
    let wrong_id = unsafe { load_provider(&path, "off", config) }
        .err()
        .unwrap();
    assert_eq!(wrong_id.code(), ErrorCode::InvalidRequest);
    // SAFETY: same fixture library with the correct ID to reach configuration validation.
    let correct_id = unsafe { load_provider(&path, "usda", config) }
        .err()
        .unwrap();
    assert_eq!(correct_id.code(), ErrorCode::Authentication);
}

#[test]
#[ignore = "requires the independently compiled OFF and USDA libraries"]
fn independent_providers_accept_default_configuration_and_reject_unknown_fields() {
    let off = library("OPENFOOD_OFF_LIBRARY");
    let usda = library("OPENFOOD_USDA_LIBRARY");
    for (path, id, valid, invalid) in [
        (
            off.as_path(),
            "off",
            br#"{"user_agent":"OpenFood Fixture/0.1 (contact@example.invalid)"}"#.as_slice(),
            br#"{"user_agent":"OpenFood Fixture/0.1 (contact@example.invalid)","unknown":true}"#
                .as_slice(),
        ),
        (
            usda.as_path(),
            "usda",
            br#"{"access":"api_key","api_key":"fixture-key"}"#.as_slice(),
            br#"{"access":"api_key","api_key":"fixture-key","unknown":true}"#.as_slice(),
        ),
    ] {
        // SAFETY: both absolute library paths point to the workspace-built fixtures.
        let provider = unsafe { load_provider(path, id, valid) }.unwrap();
        assert_eq!(provider.id(), id);
        let error = unsafe { load_provider(path, id, invalid) }.err().unwrap();
        assert_eq!(error.code(), ErrorCode::InvalidRequest);
    }
}

#[cfg(any(target_os = "linux", target_vendor = "apple"))]
#[test]
#[ignore = "requires the independently compiled OFF and USDA libraries"]
fn linked_provider_libraries_report_their_own_absolute_paths() {
    use std::{
        ffi::{CStr, OsStr, c_char},
        os::unix::ffi::OsStrExt,
        path::Path,
    };

    for (variable, symbol) in [
        (
            "OPENFOOD_OFF_LIBRARY",
            b"openfood_off_native_path_v1\0".as_slice(),
        ),
        (
            "OPENFOOD_USDA_LIBRARY",
            b"openfood_usda_native_path_v1\0".as_slice(),
        ),
    ] {
        let path = library(variable);
        // SAFETY: these are the official workspace-built provider libraries and their
        // versioned Swift path symbols. The returned C string lives with the library.
        let loaded = unsafe { libloading::Library::new(&path) }.unwrap();
        let path_fn = unsafe { loaded.get::<extern "C" fn() -> *const c_char>(symbol) }.unwrap();
        let linked = path_fn();
        assert!(!linked.is_null());
        let path_bytes = unsafe { CStr::from_ptr(linked) }.to_bytes();
        let linked_path = Path::new(OsStr::from_bytes(path_bytes));
        assert!(linked_path.is_absolute());
        assert_eq!(
            linked_path.canonicalize().unwrap(),
            path.canonicalize().unwrap()
        );
    }
}

#[derive(Default)]
struct Fixtures {
    requests: Mutex<Vec<HttpRequest>>,
}

#[async_trait]
impl HttpTransport for Fixtures {
    async fn send(
        &self,
        request: HttpRequest,
        _: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        let fixture = match request.url().host_str() {
            Some("products.example") => PRODUCT,
            Some("produce.example") if request.url().path().ends_with("/foods") => BATCH,
            Some("produce.example") => FOUNDATION,
            _ => return Err(SdkError::new(ErrorCode::Network)),
        };
        self.requests.lock().unwrap().push(request);
        Ok(HttpResponse::new(
            http::StatusCode::OK,
            http::HeaderMap::new(),
            fixture.as_bytes().to_vec(),
        ))
    }
}

#[test]
#[ignore = "requires the independently compiled OFF and USDA libraries"]
fn two_provider_libraries_share_the_core_transport_and_retain_source_data() {
    block_on(async {
        let transport = Arc::new(Fixtures::default());
        let client = OpenFoodClient::with_providers(
            ClientConfig {
                transport: Some(transport.clone()),
                ..ClientConfig::default()
            },
            official_providers(),
        )
        .unwrap();
        let cancellation = CancellationToken::new();
        let off = client
            .get_by_barcode(
                BarcodeRequest {
                    gtin: Gtin::parse("0036000291452").unwrap(),
                    options: QueryOptions {
                        providers: Some(vec!["off".into()]),
                        profile: Some(DataProfile::Full),
                        ..QueryOptions::default()
                    },
                },
                &cancellation,
            )
            .await
            .unwrap();
        assert_eq!(off.items()[0].primary().name(), "Fixture oat drink");
        let usda = client
            .get_by_id(
                IdRequest {
                    provider_id: "usda".into(),
                    external_id: "90001".into(),
                    options: QueryOptions {
                        profile: Some(DataProfile::Full),
                        include_raw_data: Some(true),
                        ..QueryOptions::default()
                    },
                },
                &cancellation,
            )
            .await
            .unwrap();
        let food = usda.items()[0].primary();
        assert_eq!(food.name(), "Synthetic foundation oats");
        assert_eq!(
            food.nutrition()
                .unwrap()
                .per_100g()
                .unwrap()
                .protein()
                .unwrap()
                .value(),
            0.0
        );
        assert_eq!(
            food.details().raw_data.as_ref().unwrap().as_str(),
            FOUNDATION
        );
        let batch = client
            .get_batch(
                BatchRequest {
                    provider_id: "usda".into(),
                    external_ids: ["90004", "90007", "90004", "90005", "90006"]
                        .map(String::from)
                        .to_vec(),
                    options: QueryOptions::default(),
                },
                &cancellation,
            )
            .await
            .unwrap();
        assert!(matches!(
            batch.items()[0].outcome(),
            BatchItemOutcome::Found { .. }
        ));
        assert!(matches!(
            batch.items()[1].outcome(),
            BatchItemOutcome::NotFound
        ));
        assert!(matches!(
            batch.items()[2].outcome(),
            BatchItemOutcome::Found { .. }
        ));
        for item in &batch.items()[3..] {
            assert!(
                matches!(item.outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Parse)
            );
        }
        {
            let requests = transport.requests.lock().unwrap();
            assert_eq!(requests.len(), 3);
            assert_eq!(requests[0].quota_scope(), Some("product"));
            assert_eq!(requests[1].quota_scope(), Some("fdc"));
            assert!(requests[2].is_retry_safe() && requests[2].body().is_some());
        }
        client.close().await;
    });
}

struct Blocked(Mutex<Option<oneshot::Sender<()>>>);

#[async_trait]
impl HttpTransport for Blocked {
    async fn send(&self, _: HttpRequest, _: &CancellationToken) -> Result<HttpResponse, SdkError> {
        let _ = self.0.lock().unwrap().take().unwrap().send(());
        pending().await
    }
}

#[test]
#[ignore = "requires the independently compiled OFF and USDA libraries"]
fn cancellation_releases_a_pending_library_operation_after_provider_removal() {
    block_on(async {
        let (notify, entered) = oneshot::channel();
        let client = OpenFoodClient::with_providers(
            ClientConfig {
                transport: Some(Arc::new(Blocked(Mutex::new(Some(notify))))),
                ..ClientConfig::default()
            },
            official_providers(),
        )
        .unwrap();
        let cancellation = CancellationToken::new();
        let work = client.get_by_id(
            IdRequest {
                provider_id: "usda".into(),
                external_id: "90001".into(),
                options: QueryOptions::default(),
            },
            &cancellation,
        );
        let remove_and_cancel = async {
            entered.await.unwrap();
            client.remove_provider("usda").unwrap();
            cancellation.cancel();
            client.close().await;
        };
        let (result, ()) = join!(work, remove_and_cancel);
        assert_eq!(result.unwrap_err().code(), ErrorCode::Cancelled);
    });
}

#[cfg(target_os = "linux")]
fn read_vm_rss_kib() -> Option<u64> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("VmRSS:") {
            return rest.split_whitespace().next()?.parse().ok();
        }
    }
    None
}

#[test]
#[ignore = "requires the independently compiled OFF and USDA libraries"]
fn repeated_load_close_failures_concurrency_and_thread_exit_preserve_memory_and_state() {
    let off = library("OPENFOOD_OFF_LIBRARY");
    let usda = library("OPENFOOD_USDA_LIBRARY");

    // 1. Exceed Plugin MAX_PROVIDERS (1024) sequentially to prove Command::Close
    //    destroys every provider handle without leaking registry entries.
    for _ in 0..1050 {
        // SAFETY: workspace-built official provider fixture.
        let provider = unsafe { load_provider(&off, "off", OFF_CONFIG) }.unwrap();
        assert_eq!(provider.id(), "off");
        drop(provider);
    }

    #[cfg(target_os = "linux")]
    let rss_before = read_vm_rss_kib();

    // 2. Exercise identity mismatch, config init failure, concurrent sessions,
    //    and normal dispatch/close on short-lived worker threads that terminate
    //    and are joined before the test succeeds (provider removal + cancellation
    //    is covered by cancellation_releases_a_pending_library_operation_after_provider_removal).
    for cycle in 0..64 {
        let off_path = off.clone();
        let usda_path = usda.clone();
        std::thread::Builder::new()
            .name(format!("provider-lifecycle-{cycle}"))
            .spawn(move || {
                // Identity mismatch and initialization failure must clean up and let thread exit.
                // SAFETY: workspace-built official provider fixtures.
                let wrong = unsafe { load_provider(&usda_path, "off", USDA_CONFIG) }
                    .err()
                    .unwrap();
                assert_eq!(wrong.code(), ErrorCode::InvalidRequest);
                let bad_cfg = unsafe { load_provider(&off_path, "off", b"{}") }
                    .err()
                    .unwrap();
                assert_eq!(bad_cfg.code(), ErrorCode::InvalidRequest);

                block_on(async {
                    let transport = Arc::new(Fixtures::default());
                    let providers = unsafe {
                        [
                            load_provider(&off_path, "off", OFF_CONFIG).unwrap(),
                            load_provider(&usda_path, "usda", USDA_CONFIG).unwrap(),
                        ]
                    };
                    let client = OpenFoodClient::with_providers(
                        ClientConfig {
                            transport: Some(transport),
                            ..ClientConfig::default()
                        },
                        providers,
                    )
                    .unwrap();
                    let cancel = CancellationToken::new();
                    let (r1, r2) = join!(
                        client.get_by_barcode(
                            BarcodeRequest {
                                gtin: Gtin::parse("0036000291452").unwrap(),
                                options: QueryOptions {
                                    providers: Some(vec!["off".into()]),
                                    ..QueryOptions::default()
                                },
                            },
                            &cancel,
                        ),
                        client.get_by_id(
                            IdRequest {
                                provider_id: "usda".into(),
                                external_id: "90001".into(),
                                options: QueryOptions::default(),
                            },
                            &cancel,
                        ),
                    );
                    assert_eq!(r1.unwrap().items()[0].primary().name(), "Fixture oat drink");
                    assert_eq!(
                        r2.unwrap().items()[0].primary().name(),
                        "Synthetic foundation oats"
                    );
                    client.close().await;
                });
            })
            .unwrap()
            .join()
            .unwrap();
    }

    #[cfg(target_os = "linux")]
    if let (Some(before), Some(after)) = (rss_before, read_vm_rss_kib()) {
        let delta_kib = after.saturating_sub(before);
        eprintln!(
            "provider-native repeated load/close RSS: before={before} KiB after={after} KiB delta={delta_kib} KiB"
        );
        assert!(
            delta_kib < 32 * 1024,
            "Unexpected unbounded RSS growth across 64 load/close thread cycles: {delta_kib} KiB"
        );
    }
}
