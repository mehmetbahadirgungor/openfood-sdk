import java.net.URI;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.usda.UsdaProvider;

public final class UsdaInstall {
    static void register(JavaOpenFoodClient client) {
        String fixtureKey = "synthetic_fixture_token";
        if (new UsdaProvider(fixtureKey).toString().contains(fixtureKey)) {
            throw new AssertionError("USDA credential exposed by toString()");
        }
        UsdaProvider.withProxy(URI.create("https://127.0.0.1:9/fdc/v1")).register(client);
    }

    public static void main(String[] args) throws Exception {
        var client = new JavaOpenFoodClient();
        register(client);
        ProviderInstall.verify(client, "usda");
    }
}
