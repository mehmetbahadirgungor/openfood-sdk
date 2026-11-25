import { Client, type Provider } from 'openfood-poc-napi';

const provider: Provider = async query => query.toUpperCase();
const client = new Client();
client.register('custom', provider);
const result: Promise<string> = client.search('custom', 'apple', 5000);
void result;
client.remove('custom');
