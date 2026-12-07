package com.example.notebook_pro

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import java.io.File
import java.io.FileInputStream
import java.io.InterruptedIOException
import java.security.MessageDigest
import java.util.zip.ZipFile

internal class UpdateFailure(val code: String, override val message: String) : Exception(message)

internal data class ApkUpdateRequest(
    val path: String,
    val sha256: String,
    val versionName: String,
    val size: Long,
) {
    companion object {
        fun from(arguments: Any?): ApkUpdateRequest {
            val values = arguments as? Map<*, *>
                ?: throw UpdateFailure("invalid_arguments", "APK arguments must be a map.")
            val path = values["path"] as? String
                ?: throw UpdateFailure("invalid_arguments", "APK path must be a string.")
            val hash = values["sha256"] as? String
                ?: throw UpdateFailure("invalid_arguments", "SHA256 must be a string.")
            val version = values["versionName"] as? String
                ?: throw UpdateFailure("invalid_arguments", "Version name must be a string.")
            // StandardMessageCodec encodes integers as Int or Long, never as Double.
            val size = when (val value = values["size"]) {
                is Int -> value.toLong()
                is Long -> value
                else -> throw UpdateFailure("invalid_arguments", "APK size must be an integer.")
            }
            if (path.isEmpty() || path.length > 4096 || path.indexOf('\u0000') >= 0 ||
                !Regex("[0-9a-f]{64}").matches(hash) || version.isBlank() ||
                version.length > 128 || size !in 1L..ApkUpdateValidator.MAX_APK_BYTES
            ) {
                throw UpdateFailure("invalid_arguments", "Invalid APK path, digest, version or size.")
            }
            return ApkUpdateRequest(path, hash, version, size)
        }
    }
}

internal data class VerifiedUpdate(
    val request: ApkUpdateRequest,
    val file: File,
    val versionName: String,
    val versionCode: Long,
) {
    fun info(): Map<String, Any> = mapOf(
        "versionName" to versionName,
        "versionCode" to versionCode,
    )
}

/** All file, ZIP, hashing and PackageManager archive work runs off the UI thread. */
internal class ApkUpdateValidator(context: Context) {
    private val context = context.applicationContext
    private val packageManager = this.context.packageManager

    fun installedInfo(): Map<String, Any> {
        val installed = installedPackage()
        val directory = updateDirectory(create = true)
        val versionName = installed.versionName
            ?: invalid("The installed version name is unavailable.")
        return mapOf(
            "versionName" to versionName,
            // Do not derive this from pubspec or strip Flutter's ABI split offset.
            "versionCode" to versionCode(installed),
            "abi" to (if (supportsArm64()) "arm64-v8a" else
                (Build.SUPPORTED_ABIS.firstOrNull() ?: "unsupported")),
            "updateDirectory" to directory.absolutePath,
        )
    }

    fun verify(request: ApkUpdateRequest): VerifiedUpdate {
        try {
            interrupted()
            if (!supportsArm64()) {
                throw UpdateFailure("unsupported_device", "This update requires an ARM64 device.")
            }
            // minSdkVersion is exposed from API 24. On older APIs, do not guess.
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
                throw UpdateFailure("unsupported_device", "APK validation requires Android 7 or newer.")
            }
            val file = privateApk(request.path)
            val before = fileSnapshot(file)
            if (before.size != request.size) invalid("APK size does not match the release.")
            verifyDigest(file, before, request)
            verifyArm64ReleaseLibraries(file)
            interrupted()
            val candidate = archivePackage(file)
            val installed = installedPackage()
            if (candidate.packageName != OWN_PACKAGE) invalid("APK package does not match this app.")
            if (candidate.versionName != request.versionName) invalid("APK version does not match the release.")
            val candidateCode = versionCode(candidate)
            if (candidateCode <= versionCode(installed)) invalid("APK is not a newer installed version.")
            val application = candidate.applicationInfo ?: invalid("APK application metadata is missing.")
            if (application.minSdkVersion < 1 || application.minSdkVersion > Build.VERSION.SDK_INT) {
                invalid("APK requires an incompatible Android version.")
            }
            if ((application.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
                invalid("Debuggable APKs cannot be installed by the updater.")
            }
            if (!candidate.splitNames.isNullOrEmpty()) invalid("A standalone APK is required.")
            // Deliberately compare current contents signers, not signing history/rotation lineage.
            if (currentSigners(candidate) != currentSigners(installed)) {
                invalid("APK signing certificates do not match the installed app.")
            }
            if (fileSnapshot(file) != before) invalid("APK changed during validation.")
            interrupted()
            return VerifiedUpdate(request.copy(path = file.absolutePath), file, request.versionName, candidateCode)
        } catch (failure: UpdateFailure) {
            throw failure
        } catch (failure: InterruptedIOException) {
            throw UpdateFailure("updater_unavailable", "APK validation was interrupted.")
        } catch (_: Exception) {
            // Do not return filesystem paths, ZIP internals or package-parser exception details.
            throw UpdateFailure("invalid_apk", "The APK could not be safely verified.")
        }
    }

    /** Only app-private cache/poppys-updates, with no symlink/hardlink escape. */
    private fun privateApk(path: String): File {
        val requested = File(path)
        if (!requested.isAbsolute || path.indexOf('\u0000') >= 0 || path.indexOf('\\') >= 0) {
            invalid("APK must be in the private update cache.")
        }
        val directory = updateDirectory(create = false)
        val root = directory.canonicalFile
        val originalPrefix = directory.absolutePath + File.separator
        val canonicalPrefix = root.path + File.separator
        val relative = when {
            path.startsWith(originalPrefix) -> path.substring(originalPrefix.length)
            path.startsWith(canonicalPrefix) -> path.substring(canonicalPrefix.length)
            else -> invalid("APK must be in the private update cache.")
        }
        val components = relative.split(File.separatorChar)
        if (components.isEmpty() || components.any { it.isEmpty() || it == "." || it == ".." }) {
            invalid("APK path is invalid.")
        }
        var component = root
        components.forEachIndexed { index, name ->
            component = File(component, name)
            val stat = Os.lstat(component.path)
            if (index == components.lastIndex) {
                if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_nlink != 1L) {
                    invalid("APK must be a regular private file.")
                }
            } else if (!OsConstants.S_ISDIR(stat.st_mode)) {
                invalid("APK parent directories must not be links.")
            }
        }
        val canonical = requested.canonicalFile
        if (!canonical.path.startsWith(canonicalPrefix) || canonical != component ||
            !canonical.name.endsWith(".apk")
        ) {
            invalid("APK must be a .apk file strictly within the update cache.")
        }
        return canonical
    }

    private fun updateDirectory(create: Boolean): File {
        val directory = File(context.cacheDir, DIRECTORY_NAME)
        val expected = File(context.cacheDir.canonicalFile, DIRECTORY_NAME)
        if (create && !expected.exists()) {
            // mkdir, not mkdirs: this can create only the designated child of private cache.
            if (!expected.mkdir() && !expected.isDirectory) invalid("Private update cache is unavailable.")
        }
        val stat = Os.lstat(expected.path)
        if (!OsConstants.S_ISDIR(stat.st_mode) || directory.canonicalFile != expected) {
            invalid("Private update cache is not a regular directory.")
        }
        return directory
    }

    private fun verifyDigest(file: File, before: FileSnapshot, request: ApkUpdateRequest) {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { stream ->
            if (snapshot(Os.fstat(stream.fd)) != before) invalid("APK changed before hashing.")
            val buffer = ByteArray(64 * 1024)
            var received = 0L
            while (true) {
                interrupted()
                val count = stream.read(buffer)
                if (count == -1) break
                received += count
                if (received > request.size || received > MAX_APK_BYTES) invalid("APK exceeds the declared size.")
                digest.update(buffer, 0, count)
            }
            if (received != request.size || snapshot(Os.fstat(stream.fd)) != before) {
                invalid("APK size or contents changed during hashing.")
            }
        }
        val expected = ByteArray(32) { index ->
            request.sha256.substring(index * 2, index * 2 + 2).toInt(16).toByte()
        }
        if (!MessageDigest.isEqual(digest.digest(), expected)) invalid("APK SHA256 does not match the release.")
    }

    private fun verifyArm64ReleaseLibraries(file: File) {
        var appLibrary = false
        var flutterLibrary = false
        var manifest = false
        val names = HashSet<String>()
        ZipFile(file).use { zip ->
            val entries = zip.entries()
            var expandedBytes = 0L
            while (entries.hasMoreElements()) {
                interrupted()
                val entry = entries.nextElement()
                val name = entry.name
                if (names.size >= MAX_ZIP_ENTRIES || !names.add(name) || name.length > 1024 ||
                    name.startsWith('/') || name.indexOf('\\') >= 0 || name.indexOf('\u0000') >= 0 ||
                    name.trimEnd('/').split('/').any { it.isEmpty() || it == "." || it == ".." }
                ) {
                    invalid("APK archive contains unsafe or duplicate entries.")
                }
                if (!entry.isDirectory) {
                    if (entry.size < 0 || entry.size > MAX_EXPANDED_BYTES - expandedBytes) {
                        invalid("APK archive exceeds safe validation limits.")
                    }
                    expandedBytes += entry.size
                }
                if (name == "AndroidManifest.xml" && !entry.isDirectory) manifest = true
                if (name == "assets/flutter_assets/kernel_blob.bin" || name.endsWith("/kernel_snapshot.dill")) {
                    invalid("APK contains a debug Flutter kernel.")
                }
                if (!name.startsWith("lib/")) continue
                if (entry.isDirectory) {
                    if (name != "lib/" && name != "lib/arm64-v8a/") {
                        invalid("APK contains incompatible native libraries.")
                    }
                    continue
                }
                val segments = name.split('/')
                if (segments.size != 3 || segments[1] != "arm64-v8a" || !segments[2].endsWith(".so") ||
                    entry.size < ELF_HEADER_BYTES || entry.size > MAX_APK_BYTES
                ) {
                    invalid("APK native libraries must be ARM64 shared libraries.")
                }
                zip.getInputStream(entry).use { stream ->
                    val header = ByteArray(ELF_HEADER_BYTES)
                    var offset = 0
                    while (offset < header.size) {
                        interrupted()
                        val count = stream.read(header, offset, header.size - offset)
                        if (count <= 0) invalid("APK contains a truncated native library.")
                        offset += count
                    }
                    if (header[0] != 0x7f.toByte() || header[1] != 'E'.code.toByte() ||
                        header[2] != 'L'.code.toByte() || header[3] != 'F'.code.toByte() ||
                        header[4] != 2.toByte() || header[5] != 1.toByte() || header[6] != 1.toByte() ||
                        header[16] != 3.toByte() || header[17] != 0.toByte() ||
                        header[18] != 183.toByte() || header[19] != 0.toByte()
                    ) {
                        invalid("APK native library is not a 64-bit ARM AOT/shared library.")
                    }
                }
                if (name == "lib/arm64-v8a/libapp.so") appLibrary = true
                if (name == "lib/arm64-v8a/libflutter.so") flutterLibrary = true
            }
        }
        if (!manifest || !appLibrary || !flutterLibrary) {
            invalid("APK is missing its manifest or ARM64 Flutter AOT libraries.")
        }
    }

    @Suppress("DEPRECATION")
    private fun installedPackage(): PackageInfo {
        if (context.packageName != OWN_PACKAGE) invalid("Installed application identity is unexpected.")
        val info = packageManager.getPackageInfo(OWN_PACKAGE, signatureFlags())
        if (info.packageName != OWN_PACKAGE) invalid("Installed package identity is unavailable.")
        return info
    }

    @Suppress("DEPRECATION")
    private fun archivePackage(file: File): PackageInfo =
        packageManager.getPackageArchiveInfo(file.path, signatureFlags())
            ?: invalid("APK package metadata or signatures are unavailable.")

    private fun signatureFlags(): Int = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        @Suppress("DEPRECATION")
        PackageManager.GET_SIGNATURES
    }

    @Suppress("DEPRECATION")
    private fun currentSigners(info: PackageInfo): Set<String> {
        val certificates = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            // GET_SIGNATURES on pre-28 devices exposes the signatures accepted by that OS.
            info.signatures
        }
        if (certificates.isNullOrEmpty()) invalid("Current APK signing certificates are unavailable.")
        val digests = certificates.map { certificate ->
            val encoded = certificate.toByteArray()
            if (encoded.isEmpty()) invalid("APK has an empty signing certificate.")
            MessageDigest.getInstance("SHA-256").digest(encoded).joinToString("") { byte ->
                "%02x".format(byte.toInt() and 0xff)
            }
        }.toSet()
        if (digests.size != certificates.size) invalid("APK signing certificate set is invalid.")
        return digests
    }

    private fun fileSnapshot(file: File): FileSnapshot = snapshot(Os.lstat(file.path))

    private fun snapshot(stat: StructStat): FileSnapshot {
        if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_nlink != 1L || stat.st_size !in 1L..MAX_APK_BYTES) {
            invalid("APK must be a regular private file of an allowed size.")
        }
        return FileSnapshot(stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime, stat.st_ctime)
    }

    private fun supportsArm64(): Boolean = Build.SUPPORTED_ABIS.contains("arm64-v8a")

    private fun interrupted() {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Interrupted")
    }

    private fun invalid(message: String): Nothing = throw UpdateFailure("invalid_apk", message)

    private data class FileSnapshot(
        val device: Long,
        val inode: Long,
        val size: Long,
        val modified: Long,
        val changed: Long,
    )

    companion object {
        const val OWN_PACKAGE = "com.example.notebook_pro"
        const val DIRECTORY_NAME = "poppys-updates"
        const val MAX_APK_BYTES = 200L * 1024L * 1024L
        private const val MAX_EXPANDED_BYTES = 512L * 1024L * 1024L
        private const val MAX_ZIP_ENTRIES = 65536
        private const val ELF_HEADER_BYTES = 64

        @Suppress("DEPRECATION")
        fun versionCode(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
    }
}
