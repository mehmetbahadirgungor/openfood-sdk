use std::{sync::Arc, time::Duration};

use openfood_poc_uniffi::{Client, Provider, SearchError};
use tokio::sync::Notify;

#[derive(Default)]
struct SlowProvider {
    entered: Notify,
    released: Notify,
}

#[async_trait::async_trait]
impl Provider for SlowProvider {
    async fn search(&self, query: String) -> Result<String, SearchError> {
        self.entered.notify_one();
        self.released.notified().await;
        Ok(query)
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn rust_provider_removal_and_cancellation() {
    tokio::time::timeout(Duration::from_secs(5), async {
        let first = Client::new();
        let second = Client::new();
        let provider = Arc::new(SlowProvider::default());
        assert!(first.register("provider".into(), provider.clone()));
        let running = tokio::spawn({
            let first = first.clone();
            async move { first.search("provider".into(), "apple".into()).await }
        });
        provider.entered.notified().await;
        assert!(first.remove("provider".into()));
        assert!(matches!(
            first.search("provider".into(), String::new()).await,
            Err(SearchError::UnknownProvider)
        ));
        provider.released.notify_one();
        assert_eq!(running.await.unwrap().unwrap(), "apple");
        assert_eq!(Arc::strong_count(&provider), 1);

        assert!(second.register("provider".into(), provider.clone()));
        let running = tokio::spawn({
            let second = second.clone();
            async move { second.search("provider".into(), "pear".into()).await }
        });
        provider.entered.notified().await;
        assert!(second.remove("provider".into()));
        assert_eq!(Arc::strong_count(&provider), 2);
        running.abort();
        assert!(running.await.unwrap_err().is_cancelled());
        assert_eq!(Arc::strong_count(&provider), 1);

        assert!(second.register("provider".into(), provider.clone()));
        assert!(
            tokio::time::timeout(
                Duration::from_millis(50),
                second.search("provider".into(), "plum".into())
            )
            .await
            .is_err()
        );
        assert!(second.remove("provider".into()));
        assert_eq!(Arc::strong_count(&provider), 1);
    })
    .await
    .unwrap();
}
