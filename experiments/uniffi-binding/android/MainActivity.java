package org.openfood.poc;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import poc.ConsumerKt;
import poc.JavaConsumer;

public final class MainActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        new Thread(() -> {
            try {
                ConsumerKt.main();
                JavaConsumer.main(new String[0]);
                Log.i("OpenFoodPoC", "PASS Kotlin and Java consumed prebuilt UniFFI AAR");
            } catch (Throwable error) {
                Log.e("OpenFoodPoC", "FAIL UniFFI Android", error);
            }
        }).start();
    }
}
