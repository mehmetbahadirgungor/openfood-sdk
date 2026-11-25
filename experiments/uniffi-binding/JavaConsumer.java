package poc;

import java.lang.ref.WeakReference;
import java.util.HashSet;
import java.util.List;
import java.util.ArrayList;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.TimeUnit;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.intrinsics.IntrinsicsKt;
import uniffi.openfood_poc_uniffi.Client;
import uniffi.openfood_poc_uniffi.CallbackHandles;
import uniffi.openfood_poc_uniffi.Provider;
import uniffi.openfood_poc_uniffi.SearchException;

public class JavaConsumer {
    private static void check(boolean condition) {
        if (!condition) {
            throw new AssertionError("Java UniFFI acceptance assertion failed");
        }
    }

    private static WeakReference<Provider> registerTracked(Client client) {
        Provider provider = new Provider() {
            @Override
            public Object search(String query, Continuation<? super String> continuation) {
                return query;
            }
        };
        check(client.register("tracked", provider));
        return new WeakReference<>(provider);
    }

    private static void verifyThreadedCalls(Client client) throws Exception {
        var workers = Executors.newFixedThreadPool(4);
        var barrier = new CyclicBarrier(4);
        List<Future<Long>> calls = new ArrayList<>();
        try {
            for (int i = 0; i < 4; i++) {
                final String query = Integer.toString(i);
                calls.add(workers.submit(() -> {
                    barrier.await(5, TimeUnit.SECONDS);
                    check(JavaFacade.search(client, "java", query).equals("new:" + query));
                    return Thread.currentThread().getId();
                }));
            }
            var threads = new HashSet<Long>();
            for (var call : calls) {
                threads.add(call.get(5, TimeUnit.SECONDS));
            }
            check(threads.size() == 4);
        } finally {
            workers.shutdownNow();
        }
        System.out.println("PASS Java shared UniFFI client on four OS threads");
    }

    public static void main(String[] args) throws Exception {
        try (Client client = new Client(); Client isolated = new Client()) {
            int handlesBeforeRegistration = CallbackHandles.count();
            WeakReference<Provider> tracked = registerTracked(client);
            check(CallbackHandles.count() == handlesBeforeRegistration + 1);
            check(tracked.get() != null);
            check(client.remove("tracked"));
            check(CallbackHandles.count() == handlesBeforeRegistration);
            System.out.println("PASS Java UniFFI callback handle released");
            // ART does not guarantee collection during this explicit-GC probe.
            if (!"Dalvik".equals(System.getProperty("java.vm.name"))) {
                for (int attempts = 0; tracked.get() != null && attempts < 50; attempts++) {
                    System.gc();
                    Thread.sleep(20);
                }
                check(tracked.get() == null);
                System.out.println("PASS Java UniFFI callback collection");
            }
            CountDownLatch entered = new CountDownLatch(1);
            CompletableFuture<String> release = new CompletableFuture<>();
            Provider callback = new Provider() {
                @Override
                public Object search(String query, Continuation<? super String> continuation) {
                    entered.countDown();
                    release.thenAcceptAsync(value -> continuation.resumeWith(value + query));
                    return IntrinsicsKt.getCOROUTINE_SUSPENDED();
                }
            };
            Provider replacement = (query, continuation) -> "new:" + query;
            check(client.register("java", callback));
            check(isolated.register("java", replacement));
            CompletableFuture<String> pending =
                    CompletableFuture.supplyAsync(() -> JavaFacade.search(client, "java", "süt"));
            try {
                check(entered.await(5, TimeUnit.SECONDS));
                check(client.remove("java"));
                check(client.register("java", replacement));
                check(JavaFacade.search(client, "java", "süt").equals("new:süt"));
                check(JavaFacade.search(isolated, "java", "pear").equals("new:pear"));
            } finally {
                release.complete("java:");
            }
            check(pending.get(5, TimeUnit.SECONDS).equals("java:süt"));

            CompletableFuture<String> broken = new CompletableFuture<>();
            broken.completeExceptionally(new IllegalArgumentException("Java provider failure"));
            check(JavaFacade.registerFuture(client, "broken", query -> broken));
            try {
                JavaFacade.searchAsync(client, "broken", "", 5000).get(5, TimeUnit.SECONDS);
                throw new AssertionError("Expected typed Java provider failure");
            } catch (ExecutionException error) {
                check(error.getCause() instanceof SearchException.ProviderFailed);
                check(error.getCause().getMessage().contains("Java provider failure"));
            }

            for (boolean timeout : new boolean[] {false, true}) {
                CountDownLatch started = new CountDownLatch(1);
                CountDownLatch stopped = new CountDownLatch(1);
                CompletableFuture<String> providerFuture = new CompletableFuture<>();
                providerFuture.whenComplete((value, error) -> stopped.countDown());
                check(JavaFacade.registerFuture(client, "slow", query -> {
                    started.countDown();
                    return providerFuture;
                }));
                CompletableFuture<String> search =
                        JavaFacade.searchAsync(client, "slow", "", timeout ? 200 : 5000);
                check(started.await(5, TimeUnit.SECONDS));
                if (timeout) {
                    try {
                        search.get(5, TimeUnit.SECONDS);
                        throw new AssertionError("Expected Java provider timeout");
                    } catch (ExecutionException error) {
                        check(error.getCause() instanceof TimeoutException);
                    }
                } else {
                    check(search.cancel(true));
                }
                check(stopped.await(5, TimeUnit.SECONDS));
                check(providerFuture.isCancelled());
                check(client.remove("slow"));
            }
            verifyThreadedCalls(client);
        }
        System.out.println("PASS Java caller and provider through UniFFI with isolation, replacement, typed errors, and cancellation");
    }
}
