#[cfg(target_arch = "wasm32")]
fn main() {}

#[cfg(not(target_arch = "wasm32"))]
fn main() {
    if !std::env::args().any(|argument| argument == "--measure") {
        return;
    }
    tokio::runtime::Builder::new_current_thread()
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
    use futures::future::join_all;
    use openfood_core::{CacheConfig, ClientConfig, OpenFoodClient};
    use openfood_provider::{
        CancellationToken, FoodProvider, ProviderCapabilities, ProviderOptions, ProviderRef,
        ProviderRestrictions, ProviderSearchPage, ProviderSearchRequest,
    };
    use openfood_types::{
        DataProfile, Food, FoodIdentity, Gtin, QueryOptions, SdkError, SearchRequest,
    };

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

    async fn search(
        client: &OpenFoodClient,
        bypass_cache: bool,
        cancellation: &CancellationToken,
    ) -> Duration {
        let start = Instant::now();
        let result = client
            .search(request(bypass_cache), cancellation)
            .await
            .unwrap();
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

    async fn measure(
        label: &str,
        source: &[Arc<Fixtures>],
        bypass_cache: bool,
        token: &CancellationToken,
    ) {
        for width in CONCURRENCY {
            let engine = client(source, Duration::from_secs(30));
            let baseline = source
                .iter()
                .map(|provider| provider.calls.load(Ordering::Relaxed))
                .sum::<usize>();
            for _ in 0..64 {
                search(&engine, bypass_cache, token).await;
            }
            let mut durations = Vec::with_capacity(SAMPLES);
            let start = Instant::now();
            for _ in 0..SAMPLES / width {
                durations.extend(
                    join_all((0..width).map(|_| search(&engine, bypass_cache, token))).await,
                );
            }
            let elapsed = start.elapsed();
            let calls = source
                .iter()
                .map(|provider| provider.calls.load(Ordering::Relaxed))
                .sum::<usize>()
                - baseline;
            let expected = if bypass_cache {
                (64 + SAMPLES) * source.len()
            } else {
                source.len()
            };
            assert_eq!(
                calls, expected,
                "fixture traffic and cache state changed for {label}"
            );
            report(label, width, durations, elapsed);
            engine.close().await;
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
        report_memory("peak_rss_kib", "VmHWM:");
    }

    fn report_memory(metric: &str, field: &str) {
        if let Ok(status) = std::fs::read_to_string("/proc/self/status")
            && let Some(value) = status.lines().find_map(|line| line.strip_prefix(field))
            && let Some(kib) = value.split_whitespace().next()
        {
            eprintln!("{metric}={kib}");
        }
    }
}
