package poc.providers;

import uniffi.openfood_poc_uniffi.Client;

public final class UsdaProvider {
    private UsdaProvider() {}

    public static boolean register(Client client) {
        return client.register("usda", (query, continuation) -> "usda:" + query);
    }
}
