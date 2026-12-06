from __future__ import annotations

import json
from dataclasses import dataclass, fields, is_dataclass
from datetime import timedelta
from enum import Enum
from typing import Any

from ._models import QueryOptions


class LogLevel(str, Enum):
    NONE = "none"
    ERROR = "error"
    WARNING = "warning"
    INFO = "info"
    DEBUG = "debug"


@dataclass(frozen=True, slots=True, kw_only=True)
class CacheConfig:
    """Client cache bounds. Zero TTL skips retention."""

    enabled: bool | None = None
    max_entries: int | None = None
    ttl: timedelta | None = None


@dataclass(frozen=True, slots=True, kw_only=True)
class RetryConfig:
    """Backoff for eligible failures. Zero retries disables retrying."""

    max_retries: int | None = None
    initial_backoff: timedelta | None = None
    max_backoff: timedelta | None = None


@dataclass(frozen=True, slots=True, kw_only=True)
class CircuitBreakerConfig:
    """Consecutive failures and cooldown for suspending provider calls."""

    failure_threshold: int | None = None
    cooldown: timedelta | None = None


@dataclass(frozen=True, slots=True, kw_only=True)
class RateLimit:
    """Maximum attempts permitted within a sliding window."""

    max_attempts: int
    window: timedelta


@dataclass(frozen=True, slots=True, kw_only=True)
class ResilienceConfig:
    """Overrides for the request deadline, retries, circuit breaker and rate limit."""

    timeout: timedelta | None = None
    retry: RetryConfig | None = None
    circuit_breaker: CircuitBreakerConfig | None = None
    rate_limit: RateLimit | None = None


@dataclass(frozen=True, slots=True, kw_only=True)
class ClientConfig:
    """Defaults for an independent client. Omitted fields use SDK defaults."""

    defaults: QueryOptions | None = None
    max_concurrent_providers: int | None = None
    cache: CacheConfig | None = None
    resilience: ResilienceConfig | None = None
    log_level: LogLevel | None = None


@dataclass(frozen=True, slots=True, kw_only=True)
class ProviderConfig:
    """Settings for one registration, including optional source limits for Python providers."""

    enabled: bool | None = None
    priority: int | None = None
    defaults: QueryOptions | None = None
    cache_ttl: timedelta | None = None
    resilience: ResilienceConfig | None = None
    max_cache_ttl: timedelta | None = None
    quota: RateLimit | None = None


def _encode_config_value(value: Any) -> dict[str, Any]:
    if isinstance(value, timedelta):
        return {
            "secs": value.days * 86_400 + value.seconds,
            "nanos": value.microseconds * 1_000,
        }
    if isinstance(value, QueryOptions):
        return value.to_dict()
    if is_dataclass(value) and not isinstance(value, type):
        return {
            field.name: getattr(value, field.name)
            for field in fields(value)
            if getattr(value, field.name) is not None
        }
    raise TypeError("Invalid OpenFood configuration value")


def _config_json(config: ClientConfig | ProviderConfig | None) -> str | None:
    return None if config is None else json.dumps(config, default=_encode_config_value)
