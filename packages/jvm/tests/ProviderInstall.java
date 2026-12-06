import java.util.Arrays;
import java.util.List;
import java.util.concurrent.TimeUnit;
import org.openfood.sdk.ErrorCode;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.ProviderInfo;
import org.openfood.sdk.ProviderOutcome;

final class ProviderInstall {
    private ProviderInstall() {}

    static void verify(JavaOpenFoodClient client, String... providers) throws Exception {
        List<String> installed = client.providers().stream().map(ProviderInfo::getId).sorted().toList();
        if (!installed.equals(Arrays.stream(providers).sorted().toList())) {
            throw new AssertionError("Unexpected installed Maven providers " + installed);
        }
        for (String provider : providers) {
            var result = client.getById(provider, "fixture.invalid").get(5, TimeUnit.SECONDS);
            if (!(result.getProviderResults().get(0).getOutcome() instanceof ProviderOutcome.Failed failure)
                    || failure.getError().getCode() != ErrorCode.INVALID_REQUEST) {
                throw new AssertionError("Native provider did not reject the fixture ID " + provider);
            }
        }
        client.closeAsync().get(5, TimeUnit.SECONDS);
        System.out.println("PASS Maven installed providers " + String.join(",", providers));
    }
}
