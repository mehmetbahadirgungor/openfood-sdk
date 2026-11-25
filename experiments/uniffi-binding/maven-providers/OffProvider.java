package poc.providers;

import uniffi.openfood_poc_uniffi.Client;

public final class OffProvider {
    private OffProvider() {}

    public static boolean register(Client client) {
        return client.register("off", (query, continuation) -> "off:" + query);
    }
}
