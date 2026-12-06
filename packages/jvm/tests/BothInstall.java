import org.openfood.sdk.JavaOpenFoodClient;

public final class BothInstall {
    public static void main(String[] args) throws Exception {
        var client = new JavaOpenFoodClient();
        OffInstall.register(client);
        UsdaInstall.register(client);
        ProviderInstall.verify(client, "off", "usda");
    }
}
