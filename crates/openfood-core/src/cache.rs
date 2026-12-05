use std::{hash::Hash, num::NonZeroUsize, sync::Arc, time::Duration};

use lru::LruCache;

/// Retention settings for a client's in-memory cache of provider responses.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CacheConfig {
    pub enabled: bool,
    pub max_entries: NonZeroUsize,
    /// Default retention after insertion. A zero duration skips caching unless overridden.
    pub ttl: Duration,
}

impl Default for CacheConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            max_entries: NonZeroUsize::new(256).unwrap(),
            ttl: Duration::from_secs(300),
        }
    }
}

/// A pending write belongs to one cache and is valid until that cache is cleared.
#[derive(Clone)]
pub(crate) struct CacheEpoch(Arc<()>);

struct CacheEntry<V> {
    value: V,
    inserted_at: Duration,
    ttl: Duration,
}

impl<V> CacheEntry<V> {
    fn is_fresh(&self, now: Duration) -> bool {
        now.saturating_sub(self.inserted_at) < self.ttl
    }
}

/// Bounded storage whose caller supplies a monotonic elapsed time and synchronizes access.
pub(crate) struct ResponseCache<K, V> {
    entries: Option<LruCache<K, CacheEntry<V>>>,
    epoch: CacheEpoch,
    default_ttl: Duration,
}

impl<K: Eq + Hash, V> ResponseCache<K, V> {
    pub(crate) fn new(config: CacheConfig) -> Self {
        Self {
            entries: config.enabled.then(|| LruCache::sparse(config.max_entries)),
            epoch: CacheEpoch(Arc::new(())),
            default_ttl: config.ttl,
        }
    }

    pub(crate) fn epoch(&self) -> CacheEpoch {
        self.epoch.clone()
    }

    /// Reads a fresh response without changing eviction order.
    pub(crate) fn peek(&self, key: &K, now: Duration) -> Option<&V> {
        self.entries
            .as_ref()?
            .peek(key)
            .filter(|entry| entry.is_fresh(now))
            .map(|entry| &entry.value)
    }

    /// Reads a fresh response and refreshes its eviction position. Its TTL stays fixed.
    pub(crate) fn get(&mut self, key: &K, now: Duration) -> Option<&V> {
        let fresh = self.peek(key, now).is_some();
        let entries = self.entries.as_mut()?;
        if fresh {
            entries.get(key).map(|entry| &entry.value)
        } else {
            entries.pop(key);
            None
        }
    }

    /// Complete a pending write if invalidation has not superseded it.
    pub(crate) fn insert_if_current(
        &mut self,
        epoch: &CacheEpoch,
        key: K,
        value: V,
        now: Duration,
        ttl: Option<Duration>,
    ) -> bool {
        let ttl = ttl.unwrap_or(self.default_ttl);
        if ttl.is_zero() || !Arc::ptr_eq(&epoch.0, &self.epoch.0) {
            return false;
        }
        let Some(entries) = &mut self.entries else {
            return false;
        };
        entries.put(
            key,
            CacheEntry {
                value,
                inserted_at: now,
                ttl,
            },
        );
        true
    }

    pub(crate) fn clear(&mut self) {
        self.epoch = CacheEpoch(Arc::new(()));
        if let Some(entries) = &mut self.entries {
            entries.clear();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cache() -> ResponseCache<&'static str, &'static str> {
        ResponseCache::new(CacheConfig {
            enabled: true,
            max_entries: NonZeroUsize::new(2).unwrap(),
            ttl: Duration::from_secs(10),
        })
    }

    #[test]
    fn eviction_order_is_based_on_successful_gets() {
        let mut cache = cache();
        let epoch = cache.epoch();
        let now = Duration::ZERO;
        assert!(cache.insert_if_current(&epoch, "a", "oldest", now, None));
        assert!(cache.insert_if_current(&epoch, "b", "second", now, None));
        assert_eq!(cache.get(&"a", now), Some(&"oldest"));
        assert_eq!(cache.peek(&"b", now), Some(&"second"));
        assert!(cache.insert_if_current(&epoch, "c", "newest", now, None));
        assert_eq!(cache.get(&"b", now), None);
        assert_eq!(cache.get(&"a", now), Some(&"oldest"));
        assert_eq!(cache.get(&"c", now), Some(&"newest"));
        assert_eq!(cache.entries.as_ref().unwrap().len(), 2);
    }

    #[test]
    fn large_capacity_does_not_allocate_until_entries_arrive() {
        let mut cache = ResponseCache::new(CacheConfig {
            max_entries: NonZeroUsize::MAX,
            ..CacheConfig::default()
        });
        assert!(cache.insert_if_current(&cache.epoch(), "a", "value", Duration::ZERO, None));
        assert_eq!(cache.get(&"a", Duration::ZERO), Some(&"value"));
    }

    #[test]
    fn hits_leave_the_original_value_and_expiration_unchanged() {
        use openfood_types::{Food, FoodDetails, FoodIdentity, Provenance, Timestamp};

        let original = Food::new(
            FoodIdentity::new("fixture", "0001", None).unwrap(),
            "Oats",
            Provenance::new(Timestamp::UNIX_EPOCH),
            FoodDetails::default(),
        )
        .unwrap();
        let config = CacheConfig::default();
        let mut cache = ResponseCache::new(config);
        let epoch = cache.epoch();
        let start = Duration::from_secs(20);
        assert!(cache.insert_if_current(&epoch, "default", original.clone(), start, None));
        assert!(cache.insert_if_current(
            &epoch,
            "short",
            original.clone(),
            start,
            Some(Duration::from_secs(2))
        ));
        assert_eq!(
            cache.get(&"short", start + Duration::from_secs(1)),
            Some(&original)
        );
        assert_eq!(cache.peek(&"short", start + Duration::from_secs(2)), None);
        assert_eq!(cache.get(&"short", start + Duration::from_secs(2)), None);
        assert!(!cache.entries.as_ref().unwrap().contains(&"short"));
        assert_eq!(
            cache.get(&"default", start + config.ttl - Duration::from_nanos(1)),
            Some(&original)
        );
        assert_eq!(cache.get(&"default", start + config.ttl), None);
    }

    #[test]
    fn stale_and_foreign_writes_cannot_repopulate_cleared_entries() {
        let mut cache = cache();
        let old_epoch = cache.epoch();
        let now = Duration::ZERO;
        assert!(cache.insert_if_current(&old_epoch, "a", "cached", now, None));
        cache.clear();
        assert_eq!(cache.get(&"a", now), None);

        let fresh_epoch = cache.epoch();
        assert!(cache.insert_if_current(&fresh_epoch, "a", "new", now, None));
        assert!(!cache.insert_if_current(&old_epoch, "a", "stale", now, None));
        let other: ResponseCache<&str, &str> = ResponseCache::new(CacheConfig::default());
        assert!(!cache.insert_if_current(&other.epoch(), "a", "foreign", now, None));
        assert_eq!(cache.get(&"a", now), Some(&"new"));
    }

    #[test]
    fn disabled_cache_and_zero_ttl_skip_retention() {
        let mut disabled = ResponseCache::new(CacheConfig {
            enabled: false,
            ..CacheConfig::default()
        });
        let epoch = disabled.epoch();
        assert!(!disabled.insert_if_current(&epoch, "key", "data", Duration::ZERO, None));
        assert!(disabled.entries.is_none());
        disabled.clear();
        assert_eq!(disabled.get(&"key", Duration::ZERO), None);

        let mut enabled = cache();
        assert!(!enabled.insert_if_current(
            &enabled.epoch(),
            "key",
            "data",
            Duration::ZERO,
            Some(Duration::ZERO)
        ));
        assert_eq!(enabled.get(&"key", Duration::ZERO), None);
    }
}
