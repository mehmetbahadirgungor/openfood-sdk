use std::{hash::Hash, num::NonZeroUsize, sync::Arc, time::Duration};

use lru::LruCache;

pub(crate) const DEFAULT_MAX_CACHE_BYTES: usize = 16 * 1024 * 1024;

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
    bytes: usize,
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
    max_bytes: usize,
    current_bytes: usize,
}

impl<K: Eq + Hash, V> ResponseCache<K, V> {
    pub(crate) fn new(config: CacheConfig) -> Self {
        Self::with_max_bytes(config, DEFAULT_MAX_CACHE_BYTES)
    }

    pub(crate) fn with_max_bytes(config: CacheConfig, max_bytes: usize) -> Self {
        Self {
            entries: config.enabled.then(|| LruCache::sparse(config.max_entries)),
            epoch: CacheEpoch(Arc::new(())),
            default_ttl: config.ttl,
            max_bytes,
            current_bytes: 0,
        }
    }

    pub(crate) fn epoch(&self) -> CacheEpoch {
        self.epoch.clone()
    }

    #[cfg(test)]
    pub(crate) fn current_bytes(&self) -> usize {
        self.current_bytes
    }

    /// Reads a fresh response without changing eviction order.
    #[cfg(test)]
    pub(crate) fn peek(&self, key: &K, now: Duration) -> Option<&V> {
        self.entries
            .as_ref()?
            .peek(key)
            .filter(|entry| entry.is_fresh(now))
            .map(|entry| &entry.value)
    }

    /// Reads a fresh cloned response and refreshes its eviction position in a single lookup.
    pub(crate) fn get_cloned(&mut self, key: &K, now: Duration) -> Option<V>
    where
        V: Clone,
    {
        let entries = self.entries.as_mut()?;
        let entry = entries.get(key)?;
        if entry.is_fresh(now) {
            return Some(entry.value.clone());
        }
        if let Some(removed) = entries.pop(key) {
            self.current_bytes = self.current_bytes.saturating_sub(removed.bytes);
        }
        None
    }

    /// Complete a pending write if invalidation has not superseded it and it fits the byte budget.
    pub(crate) fn insert_if_current(
        &mut self,
        epoch: &CacheEpoch,
        key: K,
        value: V,
        now: Duration,
        ttl: Option<Duration>,
        bytes: usize,
    ) -> bool {
        let ttl = ttl.unwrap_or(self.default_ttl);
        if ttl.is_zero() || !Arc::ptr_eq(&epoch.0, &self.epoch.0) || bytes > self.max_bytes {
            return false;
        }
        let Some(entries) = &mut self.entries else {
            return false;
        };
        if let Some(replaced) = entries.pop(&key) {
            self.current_bytes = self.current_bytes.saturating_sub(replaced.bytes);
        }
        while self.current_bytes.saturating_add(bytes) > self.max_bytes {
            let Some((_, evicted)) = entries.pop_lru() else {
                break;
            };
            self.current_bytes = self.current_bytes.saturating_sub(evicted.bytes);
        }
        if entries.len() >= entries.cap().get()
            && let Some((_, evicted)) = entries.pop_lru()
        {
            self.current_bytes = self.current_bytes.saturating_sub(evicted.bytes);
        }
        entries.put(
            key,
            CacheEntry {
                value,
                inserted_at: now,
                ttl,
                bytes,
            },
        );
        self.current_bytes = self.current_bytes.saturating_add(bytes);
        true
    }

    pub(crate) fn remove_matching(&mut self, mut predicate: impl FnMut(&K) -> bool)
    where
        K: Clone,
    {
        let Some(entries) = &mut self.entries else {
            return;
        };
        let keys: Vec<K> = entries
            .iter()
            .filter(|(key, _)| predicate(key))
            .map(|(key, _)| key.clone())
            .collect();
        for key in keys {
            if let Some(removed) = entries.pop(&key) {
                self.current_bytes = self.current_bytes.saturating_sub(removed.bytes);
            }
        }
    }

    pub(crate) fn clear(&mut self) {
        self.epoch = CacheEpoch(Arc::new(()));
        self.current_bytes = 0;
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
        assert!(cache.insert_if_current(&epoch, "a", "oldest", now, None, 10));
        assert!(cache.insert_if_current(&epoch, "b", "second", now, None, 10));
        assert_eq!(cache.get_cloned(&"a", now), Some("oldest"));
        assert_eq!(cache.peek(&"b", now), Some(&"second"));
        assert!(cache.insert_if_current(&epoch, "c", "newest", now, None, 10));
        assert_eq!(cache.get_cloned(&"b", now), None);
        assert_eq!(cache.get_cloned(&"a", now), Some("oldest"));
        assert_eq!(cache.get_cloned(&"c", now), Some("newest"));
        assert_eq!(cache.entries.as_ref().unwrap().len(), 2);
        assert_eq!(cache.current_bytes(), 20);
    }

    #[test]
    fn large_capacity_does_not_allocate_until_entries_arrive() {
        let mut cache = ResponseCache::new(CacheConfig {
            max_entries: NonZeroUsize::MAX,
            ..CacheConfig::default()
        });
        assert!(cache.insert_if_current(&cache.epoch(), "a", "value", Duration::ZERO, None, 5));
        assert_eq!(cache.get_cloned(&"a", Duration::ZERO), Some("value"));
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
        assert!(cache.insert_if_current(&epoch, "default", original.clone(), start, None, 64));
        assert!(cache.insert_if_current(
            &epoch,
            "short",
            original.clone(),
            start,
            Some(Duration::from_secs(2)),
            64
        ));
        assert_eq!(
            cache.get_cloned(&"short", start + Duration::from_secs(1)),
            Some(original.clone())
        );
        assert_eq!(cache.peek(&"short", start + Duration::from_secs(2)), None);
        assert_eq!(
            cache.get_cloned(&"short", start + Duration::from_secs(2)),
            None
        );
        assert!(!cache.entries.as_ref().unwrap().contains(&"short"));
        assert_eq!(cache.current_bytes(), 64);
        assert_eq!(
            cache.get_cloned(&"default", start + config.ttl - Duration::from_nanos(1)),
            Some(original)
        );
        assert_eq!(cache.get_cloned(&"default", start + config.ttl), None);
        assert_eq!(cache.current_bytes(), 0);
    }

    #[test]
    fn stale_and_foreign_writes_cannot_repopulate_cleared_entries() {
        let mut cache = cache();
        let old_epoch = cache.epoch();
        let now = Duration::ZERO;
        assert!(cache.insert_if_current(&old_epoch, "a", "cached", now, None, 6));
        cache.clear();
        assert_eq!(cache.current_bytes(), 0);
        assert_eq!(cache.get_cloned(&"a", now), None);

        let fresh_epoch = cache.epoch();
        assert!(cache.insert_if_current(&fresh_epoch, "a", "new", now, None, 3));
        assert!(!cache.insert_if_current(&old_epoch, "a", "stale", now, None, 5));
        let other: ResponseCache<&str, &str> = ResponseCache::new(CacheConfig::default());
        assert!(!cache.insert_if_current(&other.epoch(), "a", "foreign", now, None, 7));
        assert_eq!(cache.get_cloned(&"a", now), Some("new"));
    }

    #[test]
    fn disabled_cache_and_zero_ttl_skip_retention() {
        let mut disabled = ResponseCache::new(CacheConfig {
            enabled: false,
            ..CacheConfig::default()
        });
        let epoch = disabled.epoch();
        assert!(!disabled.insert_if_current(&epoch, "key", "data", Duration::ZERO, None, 4));
        assert!(disabled.entries.is_none());
        disabled.clear();
        assert_eq!(disabled.get_cloned(&"key", Duration::ZERO), None);

        let mut enabled = cache();
        assert!(!enabled.insert_if_current(
            &enabled.epoch(),
            "key",
            "data",
            Duration::ZERO,
            Some(Duration::ZERO),
            4
        ));
        assert_eq!(enabled.get_cloned(&"key", Duration::ZERO), None);
    }

    #[test]
    fn enforces_byte_budget_and_scoped_removal() {
        let mut cache = ResponseCache::with_max_bytes(
            CacheConfig {
                enabled: true,
                max_entries: NonZeroUsize::new(16).unwrap(),
                ttl: Duration::from_secs(60),
            },
            100,
        );
        let epoch = cache.epoch();
        let now = Duration::ZERO;
        assert!(!cache.insert_if_current(&epoch, "too-big", "x", now, None, 101));
        assert!(cache.insert_if_current(&epoch, "p1:a", "1", now, None, 60));
        assert!(cache.insert_if_current(&epoch, "p2:b", "2", now, None, 60));
        assert_eq!(cache.get_cloned(&"p1:a", now), None);
        assert_eq!(cache.get_cloned(&"p2:b", now), Some("2"));
        assert_eq!(cache.current_bytes(), 60);

        assert!(cache.insert_if_current(&epoch, "p1:c", "3", now, None, 40));
        assert_eq!(cache.current_bytes(), 100);
        cache.remove_matching(|key| key.starts_with("p1:"));
        assert_eq!(cache.get_cloned(&"p1:c", now), None);
        assert_eq!(cache.get_cloned(&"p2:b", now), Some("2"));
        assert_eq!(cache.current_bytes(), 60);
    }
}
