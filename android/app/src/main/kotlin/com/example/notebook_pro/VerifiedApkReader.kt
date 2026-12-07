package com.example.notebook_pro

import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import java.io.FileNotFoundException
import java.io.InterruptedIOException
import java.security.MessageDigest

/**
 * Rehash the final, O_NOFOLLOW-opened descriptor before handing it to another UID.
 * This prevents a replacement between validation and open from bypassing the digest.
 * The descriptor is rewound and read-only; the raw descriptor is always closed.
 */
internal fun ApkUpdateValidator.openVerifiedReadOnly(verified: VerifiedUpdate): ParcelFileDescriptor {
    val before = Os.lstat(verified.file.path)
    fun allowed(stat: StructStat): Boolean = OsConstants.S_ISREG(stat.st_mode) &&
        stat.st_nlink == 1L && stat.st_size == verified.request.size &&
        stat.st_size in 1L..ApkUpdateValidator.MAX_APK_BYTES
    fun unchanged(stat: StructStat): Boolean = allowed(stat) &&
        stat.st_dev == before.st_dev && stat.st_ino == before.st_ino &&
        stat.st_mtime == before.st_mtime && stat.st_ctime == before.st_ctime
    if (!allowed(before)) throw FileNotFoundException("APK is not an allowed regular file.")
    val descriptor = Os.open(
        verified.file.path,
        OsConstants.O_RDONLY or OsConstants.O_CLOEXEC or OsConstants.O_NOFOLLOW,
        0,
    )
    try {
        if (!unchanged(Os.fstat(descriptor))) throw FileNotFoundException("APK changed before opening.")
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var received = 0L
        while (true) {
            if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Interrupted")
            val count = Os.read(descriptor, buffer, 0, buffer.size)
            if (count == 0) break
            if (count < 0) throw FileNotFoundException("APK could not be read.")
            received += count
            if (received > verified.request.size) throw FileNotFoundException("APK exceeds its declared size.")
            digest.update(buffer, 0, count)
        }
        val expected = ByteArray(32) { index ->
            verified.request.sha256.substring(index * 2, index * 2 + 2).toInt(16).toByte()
        }
        if (received != verified.request.size || !MessageDigest.isEqual(digest.digest(), expected) ||
            !unchanged(Os.fstat(descriptor)) || !unchanged(Os.lstat(verified.file.path))
        ) {
            throw FileNotFoundException("APK changed or its digest did not match.")
        }
        Os.lseek(descriptor, 0L, OsConstants.SEEK_SET)
        return ParcelFileDescriptor.dup(descriptor)
    } finally {
        Os.close(descriptor)
    }
}
