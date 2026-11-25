package uniffi.openfood_poc_uniffi

// Compile alongside the pinned generated bindings. This probe observes the
// ownership transfer from Rust to UniFFI without depending on JVM GC timing.
object CallbackHandles {
    @JvmStatic
    fun count(): Int = FfiConverterTypeProvider.handleMap.size
}
