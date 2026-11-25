package poc;

import poc.providers.OffProvider;
import poc.providers.UsdaProvider;
import uniffi.openfood_poc_uniffi.Client;

public final class MavenProvidersConsumer {
    public static void main(String[] args) {
        try (Client client = new Client()) {
            if (!OffProvider.register(client) || !UsdaProvider.register(client)
                    || !JavaFacade.search(client, "off", "apple").equals("off:apple")
                    || !JavaFacade.search(client, "usda", "süt").equals("usda:süt")) {
                throw new AssertionError("Independent Maven providers failed to share the core");
            }
        }
        System.out.println("PASS independently installed Maven provider JARs share one UniFFI client");
    }
}
