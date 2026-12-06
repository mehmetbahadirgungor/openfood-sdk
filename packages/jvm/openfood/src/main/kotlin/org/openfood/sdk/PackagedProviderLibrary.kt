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
        if (Platform.isAndroid()) {
            androidLibraryPath()
        } else {
            val fileName = System.mapLibraryName(libraryName)
            try {
                Native.extractFromResourcePath("/${Platform.RESOURCE_PREFIX}/$fileName", resourceOwner.classLoader)
                    .also { it.deleteOnExit() }
                    .absolutePath
            } catch (_: IOException) {
                throw SDKException(ErrorCode.PROVIDER_UNAVAILABLE)
            }
        }
    }

    private fun androidLibraryPath(): String {
        // Use the Android API without introducing an Android dependency in the desktop JAR.
        val path = try {
            Class.forName("dalvik.system.BaseDexClassLoader")
                .getMethod("findLibrary", String::class.java)
                .invoke(resourceOwner.classLoader, libraryName) as? String
        } catch (_: ReflectiveOperationException) {
            null
        }
        return path?.takeIf { it.startsWith('/') } ?: throw SDKException(ErrorCode.PROVIDER_UNAVAILABLE)
    }
}
