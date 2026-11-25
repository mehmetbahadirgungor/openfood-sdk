"""Rust-backed Python package prototype for architecture comparison only."""

from .sdk import Client, ProviderError, normalize_gtin, process_documents

__all__ = ["Client", "ProviderError", "normalize_gtin", "process_documents"]
