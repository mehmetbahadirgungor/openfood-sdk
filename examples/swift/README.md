# Swift Standalone Pantry Example

This example searches an application-owned `FoodProvider` (`pantry`) using the
packaged `OpenFood` SwiftPM module.

## Build and run against a local SwiftPM archive

```sh
bash scripts/package/swift.sh /tmp/openfood-swift-dist
work=$(mktemp -d)
tar -C "$work" -xf /tmp/openfood-swift-dist/openfood-swift-0.1.0.tar.gz
cp -R examples/swift "$work/pantry-example"

# On Linux, export pkg-config and shared-library paths from the extracted archive:
export PKG_CONFIG_PATH="$work/openfood/Native/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="$work/openfood/Native/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

swift run --package-path "$work/pantry-example"
```

Expected output:

```text
Rolled oats (pantry)
```
