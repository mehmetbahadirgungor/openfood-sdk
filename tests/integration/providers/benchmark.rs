#[cfg(target_arch = "wasm32")]
fn main() {}

#[cfg(not(target_arch = "wasm32"))]
fn main() {
    if !std::env::args().any(|argument| argument == "--measure") {
        return;
    }
    tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap()
        .block_on(native::run());
}

#[cfg(not(target_arch = "wasm32"))]
mod native {
    use std::{
        hint::black_box,
        sync::{
            Arc,
            atomic::{AtomicUsize, Ordering},
        },
        time::{Duration, Instant},
    };

    use async_trait::async_trait;
    use openfood_core::{CacheConfig, ClientConfig, OpenFoodClient};
    use openfood_off::OpenFoodFacts;
    use openfood_provider::{
        CancellationToken, FoodProvider, ProviderCapabilities, ProviderOptions, ProviderRef,
        ProviderRestrictions, ProviderSearchPage, ProviderSearchRequest,
    };
    use openfood_types::{
        BarcodeRequest, DataProfile, Food, FoodIdentity, Gtin, QueryOptions, SdkError,
        SearchRequest,
    };
    use openfood_usda::UsdaProvider;
    use tokio::{sync::Barrier, task::JoinSet};

    const FIXTURE: &str = include_str!("../../fixtures/common/food.json");
    const CONCURRENCY: [usize; 4] = [1, 8, 32, 128];
    const SAMPLES: usize = 2_048;

    struct Fixtures {
        id: &'static str,
        foods: Vec<Food>,
        calls: AtomicUsize,
    }

    impl Fixtures {
        fn new(id: &'static str, fixture: &Food, entries: usize) -> Self {
            let foods = (0..entries)
                .map(|index| {
                    let gtin = (0..10)
                        .find_map(|digit| Gtin::parse(&format!("1{index:010}{digit}")).ok())
                        .expect("synthetic GTIN with valid check digit");
                    Food::new(
                        FoodIdentity::new(id, index.to_string(), Some(gtin)).unwrap(),
                        fixture.name(),
                        fixture.provenance().clone(),
                        fixture.details().clone(),
                    )
                    .unwrap()
                })
                .collect();
            Self {
                id,
                foods,
                calls: AtomicUsize::new(0),
            }
        }
    }

    #[async_trait]
    impl FoodProvider for Fixtures {
        fn id(&self) -> &str {
            self.id
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                text_search: true,
                restrictions: ProviderRestrictions {
                    allow_caching: true,
                    ..Default::default()
                },
                ..Default::default()
            }
        }

        async fn search(
            &self,
            _: &ProviderSearchRequest,
            _: &ProviderOptions,
        ) -> Result<ProviderSearchPage, SdkError> {
            self.calls.fetch_add(1, Ordering::Relaxed);
            tokio::task::yield_now().await;
            Ok(ProviderSearchPage {
                foods: self.foods.clone(),
                total_count: Some(self.foods.len() as u64),
                ..Default::default()
            })
        }
    }

    fn client(providers: &[Arc<Fixtures>], ttl: Duration) -> OpenFoodClient {
        OpenFoodClient::with_providers(
            ClientConfig {
                cache: CacheConfig {
                    ttl,
                    ..Default::default()
                },
                ..Default::default()
            },
            providers
                .iter()
                .map(|provider| provider.clone() as ProviderRef),
        )
        .unwrap()
    }

    fn request(bypass_cache: bool) -> SearchRequest {
        SearchRequest {
            query: "fixture oats".to_owned(),
            options: QueryOptions {
                profile: Some(DataProfile::Full),
                bypass_cache: Some(bypass_cache),
                ..Default::default()
            },
        }
    }

    async fn search_query(
        client: &OpenFoodClient,
        query: String,
        bypass_cache: bool,
        cancellation: &CancellationToken,
    ) -> Duration {
        let start = Instant::now();
        let req = SearchRequest {
            query,
            options: QueryOptions {
                profile: Some(DataProfile::Full),
                bypass_cache: Some(bypass_cache),
                ..Default::default()
            },
        };
        let result = client.search(req, cancellation).await.unwrap();
        let elapsed = start.elapsed();
        assert!(!result.result().items().is_empty());
        assert!(
            result
                .result()
                .provider_results()
                .iter()
                .all(|entry| entry.outcome().error().is_none())
        );
        black_box(result);
        elapsed
    }

    async fn search(
        client: &OpenFoodClient,
        bypass_cache: bool,
        cancellation: &CancellationToken,
    ) -> Duration {
        search_query(
            client,
            "fixture oats".to_owned(),
            bypass_cache,
            cancellation,
        )
        .await
    }

    async fn measure(
        label: &str,
        source: &[Arc<Fixtures>],
        bypass_cache: bool,
        token: &CancellationToken,
    ) {
        for width in CONCURRENCY {
            let engine = Arc::new(client(source, Duration::from_secs(30)));
            let baseline = source
                .iter()
                .map(|provider| provider.calls.load(Ordering::Relaxed))
                .sum::<usize>();
            let warmups = if bypass_cache { 64 } else { 1 };
            for _ in 0..warmups {
                search(&engine, bypass_cache, token).await;
            }
            let mut durations = Vec::with_capacity(SAMPLES);
            let start = Instant::now();
            for _ in 0..SAMPLES / width {
                let barrier = Arc::new(Barrier::new(width));
                let mut set = JoinSet::new();
                for _ in 0..width {
                    let engine = Arc::clone(&engine);
                    let token = token.clone();
                    let barrier = Arc::clone(&barrier);
                    set.spawn(async move {
                        barrier.wait().await;
                        search(&engine, bypass_cache, &token).await
                    });
                }
                while let Some(res) = set.join_next().await {
                    durations.push(res.unwrap());
                }
            }
            let elapsed = start.elapsed();
            let calls = source
                .iter()
                .map(|provider| provider.calls.load(Ordering::Relaxed))
                .sum::<usize>()
                - baseline;
            let expected = if bypass_cache {
                (warmups + SAMPLES) * source.len()
            } else {
                source.len()
            };
            assert_eq!(
                calls, expected,
                "fixture traffic and cache state changed for {label}"
            );
            report(label, width, durations, elapsed);
            Arc::try_unwrap(engine)
                .unwrap_or_else(|_| panic!("all benchmark workers joined"))
                .close()
                .await;
        }
    }

    fn report(label: &str, concurrency: usize, mut durations: Vec<Duration>, elapsed: Duration) {
        durations.sort_unstable();
        let count = durations.len();
        let micros = |percent: usize| {
            durations[(count * percent).div_ceil(100) - 1].as_secs_f64() * 1_000_000.0
        };
        println!(
            "{label},{concurrency},{count},{:.2},{:.2},{:.2},{:.2}",
            micros(50),
            micros(95),
            micros(99),
            count as f64 / elapsed.as_secs_f64()
        );
    }

    pub async fn run() {
        report_memory("initial_rss_kib", "VmRSS:");
        let fixture = serde_json::from_str::<Food>(FIXTURE).unwrap();
        let one = [Arc::new(Fixtures::new("fixture-a", &fixture, 4))];
        let both = [
            one[0].clone(),
            Arc::new(Fixtures::new("fixture-b", &fixture, 4)),
        ];
        let large = [
            Arc::new(Fixtures::new("fixture-a", &fixture, 128)),
            Arc::new(Fixtures::new("fixture-b", &fixture, 128)),
        ];
        let token = CancellationToken::new();

        println!("scenario,concurrency,samples,p50_us,p95_us,p99_us,wall_clock_samples_per_second");
        let start = Instant::now();
        let mut durations = Vec::with_capacity(512);
        for _ in 0..durations.capacity() {
            let begin = Instant::now();
            let engine = black_box(client(&one, Duration::from_secs(30)));
            durations.push(begin.elapsed());
            engine.close().await;
        }
        report("init_and_register", 1, durations, start.elapsed());
        measure("single_provider_uncached", &one, true, &token).await;
        measure("two_providers_uncached", &both, true, &token).await;
        measure("two_providers_cache_hit", &both, false, &token).await;

        let engine = client(&large, Duration::from_secs(30));
        let page = engine.search(request(true), &token).await.unwrap();
        let groups = page.result().items();
        assert_eq!(groups.len(), 128);
        assert!(groups.iter().all(|group| group.alternatives().len() == 1));
        engine.close().await;
        measure("large_group_deduplication", &large, true, &token).await;

        let source = [Arc::new(Fixtures::new("fixture-ttl", &fixture, 4))];
        let engine = client(&source, Duration::from_millis(4));
        search(&engine, false, &token).await;
        let start = Instant::now();
        let mut expired = Vec::with_capacity(64);
        for _ in 0..expired.capacity() {
            tokio::time::sleep(Duration::from_millis(8)).await;
            expired.push(search(&engine, false, &token).await);
        }
        assert_eq!(source[0].calls.load(Ordering::Relaxed), expired.len() + 1);
        report("cache_ttl_expired", 1, expired, start.elapsed());
        engine.close().await;

        // Sustained cache-churn workload with bounded cache entries to verify RSS stability.
        report_memory("sustained_before_rss_kib", "VmRSS:");
        let churn_engine = Arc::new(
            OpenFoodClient::with_providers(
                ClientConfig {
                    cache: CacheConfig {
                        ttl: Duration::from_secs(30),
                        max_entries: std::num::NonZeroUsize::new(64).unwrap(),
                        ..Default::default()
                    },
                    ..Default::default()
                },
                one.iter().map(|provider| provider.clone() as ProviderRef),
            )
            .unwrap(),
        );
        let mut churn_durations = Vec::with_capacity(2_000);
        let churn_start = Instant::now();
        for round in 0..(2_000 / 8) {
            let barrier = Arc::new(Barrier::new(8));
            let mut set = JoinSet::new();
            for lane in 0..8 {
                let engine = Arc::clone(&churn_engine);
                let token = token.clone();
                let barrier = Arc::clone(&barrier);
                let q = format!("fixture oats {}", (round * 8 + lane) % 256);
                set.spawn(async move {
                    barrier.wait().await;
                    search_query(&engine, q, false, &token).await
                });
            }
            while let Some(res) = set.join_next().await {
                churn_durations.push(res.unwrap());
            }
        }
        report(
            "sustained_cache_churn",
            8,
            churn_durations,
            churn_start.elapsed(),
        );
        report_memory("sustained_after_rss_kib", "VmRSS:");
        Arc::try_unwrap(churn_engine)
            .unwrap_or_else(|_| panic!("all churn workers joined"))
            .close()
            .await;

        if let Ok(base) = std::env::var("OPENFOOD_BENCH_HTTPS_BASE") {
            run_https_e2e(&base, &token).await;
        }
        report_memory("peak_rss_kib", "VmHWM:");
    }

    async fn run_https_e2e(base: &str, token: &CancellationToken) {
        let off: ProviderRef = Arc::new(
            OpenFoodFacts::with_endpoints(
                "OpenFood Benchmark/0.1 (https://github.com/mehmetbahadirgungor/openfood-sdk)",
                &format!("{base}/off"),
                &format!("{base}/off"),
            )
            .unwrap(),
        );
        let usda: ProviderRef =
            Arc::new(UsdaProvider::with_proxy(&format!("{base}/usda/fdc/v1")).unwrap());
        let engine =
            Arc::new(OpenFoodClient::with_providers(ClientConfig::default(), [off, usda]).unwrap());
        let gtin = Gtin::parse("0036000291452").unwrap();
        // Warm up loopback TLS + USDA proxy path (keep OFF under its 10/min search and 15/min product quotas).
        for _ in 0..4 {
            let page = engine
                .search(
                    SearchRequest {
                        query: "oats".into(),
                        options: QueryOptions {
                            providers: Some(vec!["usda".into()]),
                            profile: Some(DataProfile::Nutrition),
                            bypass_cache: Some(true),
                            ..Default::default()
                        },
                    },
                    token,
                )
                .await
                .unwrap();
            assert!(!page.result().items().is_empty());
        }
        for width in [1usize, 8usize] {
            let samples = 128usize;
            let mut search_durs = Vec::with_capacity(samples);
            let s_start = Instant::now();
            for _ in 0..(samples / width) {
                let barrier = Arc::new(Barrier::new(width));
                let mut set = JoinSet::new();
                for _ in 0..width {
                    let engine = Arc::clone(&engine);
                    let token = token.clone();
                    let barrier = Arc::clone(&barrier);
                    set.spawn(async move {
                        barrier.wait().await;
                        let start = Instant::now();
                        let page = engine
                            .search(
                                SearchRequest {
                                    query: "oats".into(),
                                    options: QueryOptions {
                                        providers: Some(vec!["usda".into()]),
                                        profile: Some(DataProfile::Nutrition),
                                        bypass_cache: Some(true),
                                        ..Default::default()
                                    },
                                },
                                &token,
                            )
                            .await
                            .unwrap();
                        assert!(!page.result().items().is_empty());
                        black_box(page);
                        start.elapsed()
                    });
                }
                while let Some(res) = set.join_next().await {
                    search_durs.push(res.unwrap());
                }
            }
            report(
                "https_e2e_usda_search",
                width,
                search_durs,
                s_start.elapsed(),
            );

            let mut id_durs = Vec::with_capacity(samples);
            let i_start = Instant::now();
            for _ in 0..(samples / width) {
                let barrier = Arc::new(Barrier::new(width));
                let mut set = JoinSet::new();
                for _ in 0..width {
                    let engine = Arc::clone(&engine);
                    let token = token.clone();
                    let barrier = Arc::clone(&barrier);
                    set.spawn(async move {
                        barrier.wait().await;
                        let start = Instant::now();
                        let res = engine
                            .get_by_id(
                                openfood_types::IdRequest {
                                    provider_id: "usda".into(),
                                    external_id: "90001".into(),
                                    options: QueryOptions {
                                        profile: Some(DataProfile::Nutrition),
                                        bypass_cache: Some(true),
                                        ..Default::default()
                                    },
                                },
                                &token,
                            )
                            .await
                            .unwrap();
                        assert!(!res.items().is_empty());
                        black_box(res);
                        start.elapsed()
                    });
                }
                while let Some(res) = set.join_next().await {
                    id_durs.push(res.unwrap());
                }
            }
            report("https_e2e_usda_id", width, id_durs, i_start.elapsed());
        }

        let mut off_search_durs = Vec::with_capacity(8);
        let os_start = Instant::now();
        for _ in 0..8 {
            let start = Instant::now();
            let page = engine
                .search(
                    SearchRequest {
                        query: "oats".into(),
                        options: QueryOptions {
                            providers: Some(vec!["off".into()]),
                            profile: Some(DataProfile::Basic),
                            bypass_cache: Some(true),
                            ..Default::default()
                        },
                    },
                    token,
                )
                .await
                .unwrap();
            assert!(!page.result().items().is_empty());
            black_box(page);
            off_search_durs.push(start.elapsed());
        }
        report(
            "https_e2e_off_search",
            1,
            off_search_durs,
            os_start.elapsed(),
        );

        let mut off_barcode_durs = Vec::with_capacity(8);
        let ob_start = Instant::now();
        for _ in 0..8 {
            let start = Instant::now();
            let res = engine
                .get_by_barcode(
                    BarcodeRequest {
                        gtin: gtin.clone(),
                        options: QueryOptions {
                            providers: Some(vec!["off".into()]),
                            profile: Some(DataProfile::Nutrition),
                            bypass_cache: Some(true),
                            ..Default::default()
                        },
                    },
                    token,
                )
                .await
                .unwrap();
            assert!(!res.items().is_empty());
            black_box(res);
            off_barcode_durs.push(start.elapsed());
        }
        report(
            "https_e2e_off_barcode",
            1,
            off_barcode_durs,
            ob_start.elapsed(),
        );

        Arc::try_unwrap(engine)
            .unwrap_or_else(|_| panic!("all HTTPS E2E workers joined"))
            .close()
            .await;
    }

    #[cfg(target_os = "linux")]
    fn report_memory(metric: &str, field: &str) {
        if let Ok(status) = std::fs::read_to_string("/proc/self/status")
            && let Some(value) = status.lines().find_map(|line| line.strip_prefix(field))
            && let Some(kib) = value.split_whitespace().next()
        {
            eprintln!("{metric}={kib}");
        }
    }

    #[cfg(target_os = "macos")]
    fn report_memory(metric: &str, field: &str) {
        // The launcher independently reports maximum RSS via Darwin time -l.
        if field == "VmRSS:" {
            let output = std::process::Command::new("ps")
                .args(["-o", "rss=", "-p", &std::process::id().to_string()])
                .output()
                .expect("measure macOS process RSS");
            assert!(output.status.success());
            let kib = String::from_utf8(output.stdout).expect("RSS is a decimal value");
            eprintln!("{metric}={}", kib.trim().parse::<u64>().expect("RSS value"));
        }
    }

    #[cfg(target_os = "windows")]
    fn report_memory(metric: &str, field: &str) {
        let property = if field == "VmHWM:" {
            "PeakWorkingSet64"
        } else {
            "WorkingSet64"
        };
        let script = format!("(Get-Process -Id {}).{property}", std::process::id());
        let output = std::process::Command::new("powershell.exe")
            .args(["-NoProfile", "-NonInteractive", "-Command", &script])
            .output()
            .expect("measure Windows process working set");
        assert!(output.status.success());
        let bytes = String::from_utf8(output.stdout).expect("working set is a decimal value");
        eprintln!(
            "{metric}={}",
            bytes.trim().parse::<u64>().expect("working-set value") / 1024
        );
    }

    #[cfg(not(any(target_os = "linux", target_os = "macos", target_os = "windows")))]
    fn report_memory(_metric: &str, _field: &str) {}
}
