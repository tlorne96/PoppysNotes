package com.example.notebook_pro

import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.core.content.FileProvider
import java.io.FileNotFoundException
import java.util.concurrent.ConcurrentHashMap

/** Device-compatible FileProvider subclass; never accepts a write-capable open or deletion. */
class UpdateFileProvider : FileProvider() {
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("Updates are shared read-only.")
        val app = context ?: throw FileNotFoundException("Update provider is unavailable.")
        if (uri.scheme != "content" || uri.authority != "${app.packageName}.updates" ||
            uri.query != null || uri.fragment != null
        ) {
            throw FileNotFoundException("Invalid update URI.")
        }
        val ticket = tickets[uri.toString()] ?: throw FileNotFoundException("Update read grant is unavailable.")
        if (SystemClock.elapsedRealtime() >= ticket.expiresAt) {
            tickets.remove(uri.toString(), ticket)
            throw FileNotFoundException("Update read grant has expired.")
        }
        try {
            // ContentProvider open runs on the Binder pool, not the activity's UI thread.
            // Rehash/recheck package, current signers and version at the point of use.
            val validator = ApkUpdateValidator(app)
            val verified = validator.verify(ticket.request)
            val canonicalUri = getUriForFile(app, "${app.packageName}.updates", verified.file)
            if (canonicalUri != uri) throw FileNotFoundException("Update URI does not match the verified APK.")
            return validator.openVerifiedReadOnly(verified)
        } catch (_: Exception) {
            tickets.remove(uri.toString(), ticket)
            throw FileNotFoundException("The update APK could not be safely opened.")
        }
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
        throw SecurityException("Updates are shared read-only.")
    }

    companion object {
        private const val TICKET_LIFETIME_MS = 30L * 60L * 1000L
        private const val MAX_TICKETS = 8
        private val tickets = ConcurrentHashMap<String, ReadTicket>()

        @Synchronized
        internal fun allow(verified: VerifiedUpdate, uri: Uri) {
            val now = SystemClock.elapsedRealtime()
            tickets.entries.removeAll { it.value.expiresAt <= now }
            // A manual update needs only one ticket; cap concurrent historical grants.
            if (tickets.size >= MAX_TICKETS) {
                tickets.entries.minByOrNull { it.value.expiresAt }?.let {
                    tickets.remove(it.key, it.value)
                }
            }
            tickets[uri.toString()] = ReadTicket(verified.request, now + TICKET_LIFETIME_MS)
        }

        internal fun disallow(uri: Uri) {
            tickets.remove(uri.toString())
        }

        private data class ReadTicket(val request: ApkUpdateRequest, val expiresAt: Long)
    }
}
