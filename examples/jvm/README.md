# JVM (Kotlin & Java) Standalone Pantry Examples

These examples search an application-owned `FoodProvider` (`pantry`) using the
packaged `openfood-jvm` JAR (which bundles the host native library) from both
Kotlin coroutines and Java `CompletableFuture`.

## Build and run against the local Maven artifact

```sh
bash scripts/package/jvm.sh /tmp/openfood-jvm-dist
# Ensure Kotlin stdlib, coroutines, serialization, and JNA JARs are on classpath:
# openfood_jar=/tmp/openfood-jvm-dist/openfood-jvm-0.1.0.jar

kotlinc examples/jvm/src/main/kotlin/PantryExample.kt -jvm-target 17 -Werror \
  -classpath "$openfood_jar:$deps" -include-runtime -d /tmp/pantry-kotlin.jar
java -cp "/tmp/pantry-kotlin.jar:$deps" PantryExampleKt

javac --release 17 -Werror -classpath "$openfood_jar:$deps" \
  -d /tmp/pantry-java examples/jvm/src/main/java/JavaPantryExample.java
java -cp "/tmp/pantry-java:$openfood_jar:$deps" JavaPantryExample
```

Expected output (both Kotlin and Java):

```text
Rolled oats (pantry)
```
