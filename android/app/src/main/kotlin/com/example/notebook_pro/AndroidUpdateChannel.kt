package com.example.notebook_pro

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

/** One lifecycle-owned worker; Flutter replies and user-facing intents stay on the main thread. */
internal class AndroidUpdateChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "com.example.notebook_pro/updates")
    private val main = Handler(Looper.getMainLooper())
    private val disposed = AtomicBoolean(false)
    private val validator = ApkUpdateValidator(activity)
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "poppys-apk-verifier").apply { isDaemon = true }
    }
    // Accessed only on the main thread, including disposal.
    private val pending = HashSet<MethodChannel.Result>()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed.get() || activity.isFinishing || activity.isDestroyed) {
            result.error("updater_unavailable", "The update activity is no longer available.", null)
            return
        }
        try {
            when (call.method) {
                "getInstalledInfo" -> background(result, { validator.installedInfo() }) { result.success(it) }
                "canInstallUpdates" -> result.success(canInstall())
                "requestInstallPermission" -> {
                    requestInstallPermission()
                    result.success(null)
                }
                "verifyApk" -> {
                    val request = ApkUpdateRequest.from(call.arguments)
                    background(result, { validator.verify(request) }) { result.success(it.info()) }
                }
                "installApk" -> {
                    val request = ApkUpdateRequest.from(call.arguments)
                    // Always repeat complete validation, even after a successful verifyApk.
                    background(result, {
                        val verified = validator.verify(request)
                        val uri = FileProvider.getUriForFile(
                            activity.applicationContext,
                            "${activity.packageName}.updates",
                            verified.file,
                        )
                        InstallCandidate(verified, uri)
                    }) { candidate ->
                        if (!canInstall()) {
                            throw UpdateFailure(
                                "install_permission_required",
                                "Allow installation from this app, then tap Install again.",
                            )
                        }
                        launchInstaller(candidate)
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        } catch (failure: Exception) {
            replyError(result, failure)
        }
    }

    private fun canInstall(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
        activity.packageManager.canRequestPackageInstalls()

    private fun requestInstallPermission() {
        if (canInstall()) return
        // This method is called only for an explicit UI action. There is deliberately no
        // onResume/onActivityResult handler that might install after returning from settings.
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${activity.packageName}"),
        )
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            throw UpdateFailure("install_settings_unavailable", "Unknown-app installation settings are unavailable.")
        } catch (_: SecurityException) {
            throw UpdateFailure("install_settings_unavailable", "Android did not allow installation settings to open.")
        }
    }

    private fun launchInstaller(candidate: InstallCandidate) {
        val uri = candidate.uri
        // The provider grants reads only for this independently verified request and
        // revalidates on open. There are no persistent, write, prefix or broad grants.
        UpdateFileProvider.allow(candidate.verified, uri)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            clipData = ClipData.newRawUri("Poppy's Notes update", uri)
        }
        try {
            // ACTION_VIEW opens Android's confirmation UI; no silent PackageInstaller session.
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            UpdateFileProvider.disallow(uri)
            throw UpdateFailure("installer_unavailable", "No Android APK installer is available.")
        } catch (_: SecurityException) {
            UpdateFileProvider.disallow(uri)
            if (!canInstall()) {
                throw UpdateFailure("install_permission_required", "Allow installation from this app, then tap Install again.")
            }
            throw UpdateFailure("installer_unavailable", "Android did not allow the installer to open.")
        } catch (failure: Exception) {
            UpdateFileProvider.disallow(uri)
            throw failure
        }
    }

    private fun <T> background(result: MethodChannel.Result, task: () -> T, success: (T) -> Unit) {
        pending.add(result)
        try {
            worker.execute {
                if (disposed.get()) return@execute
                try {
                    val value = task()
                    main.post {
                        if (disposed.get() || !pending.remove(result)) return@post
                        if (activity.isFinishing || activity.isDestroyed) {
                            result.error("updater_unavailable", "The update activity is no longer available.", null)
                        } else {
                            try {
                                success(value)
                            } catch (failure: Exception) {
                                replyError(result, failure)
                            }
                        }
                    }
                } catch (failure: Exception) {
                    main.post {
                        if (!disposed.get() && pending.remove(result)) replyError(result, failure)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            pending.remove(result)
            throw UpdateFailure("updater_unavailable", "The updater has been closed.")
        }
    }

    private fun replyError(result: MethodChannel.Result, failure: Exception) {
        if (failure is UpdateFailure) {
            result.error(failure.code, failure.message, null)
        } else {
            result.error("update_failed", "The Android update operation could not be completed safely.", null)
        }
    }

    fun dispose() {
        if (!disposed.compareAndSet(false, true)) return
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
        pending.toList().forEach {
            it.error("updater_unavailable", "The updater has been closed.", null)
        }
        pending.clear()
        main.removeCallbacksAndMessages(null)
        // Do not revoke the installer's short-lived ticket on activity teardown: a
        // confirmed installer may still be reading it. Tickets expire independently.
    }

    private data class InstallCandidate(val verified: VerifiedUpdate, val uri: Uri)
}
