const native = require('./core.node');

class SearchTimeout extends Error {}
class ProviderError extends Error {}

class Client {
  #native = new native.Client();
  #active = new Map();
  #next = 0;

  register(id, provider) {
    const active = this.#active;
    return this.#native.register(id, async (error, query, operation) => {
      if (error) throw error;
      const signal = active.get(operation)?.signal;
      if (!signal) throw new DOMException('Search ended', 'AbortError');
      signal.throwIfAborted();
      let abort;
      const cancelled = new Promise((_, reject) => {
        abort = () => reject(signal.reason);
        signal.addEventListener('abort', abort, { once: true });
      });
      try {
        return await Promise.race([cancelled, provider(query, signal)]);
      } finally {
        signal.removeEventListener('abort', abort);
      }
    });
  }

  remove(id) {
    return this.#native.remove(id);
  }

  async search(id, query, timeoutMs, signal) {
    signal?.throwIfAborted();
    const controller = new AbortController();
    const operation = this.#next;
    this.#next = (operation + 1) >>> 0;
    if (this.#active.has(operation)) throw new RangeError('Too many active searches');
    this.#active.set(operation, controller);
    const abort = () => controller.abort(signal.reason);
    signal?.addEventListener('abort', abort, { once: true });
    try {
      return await this.#native.search(id, query, timeoutMs, operation);
    } catch (error) {
      if (controller.signal.aborted) throw controller.signal.reason;
      if (error.code === 'Cancelled') {
        const timeout = new SearchTimeout(error.message, { cause: error });
        controller.abort(timeout);
        throw timeout;
      }
      throw new ProviderError(error.message, { cause: error });
    } finally {
      signal?.removeEventListener('abort', abort);
      this.#active.delete(operation);
    }
  }
}

module.exports = { Client, ProviderError, SearchTimeout };
