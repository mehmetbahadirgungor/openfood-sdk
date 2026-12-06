import java.net.URI;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.off.OpenFoodFactsProvider;

public final class OffInstall {
    static void register(JavaOpenFoodClient client) {
        URI endpoint = URI.create("https://127.0.0.1:9");
        var endpoints = new OpenFoodFactsProvider.Endpoints(endpoint, endpoint);
        new OpenFoodFactsProvider("OpenFood JVM fixture/0.1 (contact@example.invalid)", endpoints).register(client);
    }

    public static void main(String[] args) throws Exception {
        var client = new JavaOpenFoodClient();
        register(client);
        ProviderInstall.verify(client, "off");
    }
}
