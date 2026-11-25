export function register(client) {
  return client.register('off', async query => 'off:' + query);
}
