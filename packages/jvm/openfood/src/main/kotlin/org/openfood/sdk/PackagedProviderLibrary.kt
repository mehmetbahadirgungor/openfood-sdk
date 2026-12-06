package org.openfood.sdk

import com.sun.jna.Native
import com.sun.jna.Platform
import java.io.IOException

/** Resolves a trusted provider's native library from its installed Maven artifact. */
class PackagedProviderLibrary(private val libraryName: String, private val resourceOwner: Class<*>) {
    init {
        require(libraryName.matches(Regex("[a-z0-9_]+"))) { "Invalid OpenFood native library name" }
    }

    internal val path: String by lazy {
        val fileName = System.mapLibraryName(libraryName)
        if (Platform.isAndroid()) {
            // The Android linker resolves installed JNI libraries in the app namespace.
            fileName
        } else {
            try {
                Native.extractFromResourcePath("/${Platform.RESOURCE_PREFIX}/$fileName", resourceOwner.classLoader).absolutePath
            } catch (_: IOException) {
                throw SDKException(ErrorCode.PROVIDER_UNAVAILABLE)
            }
        }
    }
}
