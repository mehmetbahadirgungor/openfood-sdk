export function register(client) {
  return client.register('usda', async query => 'usda:' + query);
}
