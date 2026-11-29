package io.github.dshu.easy_dsh

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The native side of the in-app update: which ABIs this APK runs as, and the
 * hand-off of a downloaded APK to Android's package installer.
 *
 * The installer runs in its own process. [installApk] returns as soon as the
 * installer has been opened; the system UI then asks the user to confirm the
 * install and reports its own failures (a cancelled install, a package that
 * cannot be parsed). The APK lives in the app cache and is shared through a
 * `FileProvider` (see `AndroidManifest.xml` and `res/xml/file_paths.xml`).
 */
internal class UpdateChannel(private val activity: Activity) {
    companion object {
        /** The channel the Dart side (`ChannelUpdatePlatform`) talks on. */
        const val CHANNEL_NAME = "easy_dsh/update"

        private const val MIME_TYPE_APK = "application/vnd.android.package-archive"
    }

    /** Registers the channel handler on [engine]. */
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "installApk" -> installApk(call.argument<String>("path"), result)
                    "openInstallSettings" -> openInstallSettings(result)
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Opens the per-app "install unknown apps" page Android 8+ requires before
     * [installApk] may hand an APK to the package installer.
     */
    private fun openInstallSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            // Before Android 8 the permission is granted at install time and
            // there is no such page; the app cannot be in this state.
            result.error("unsupported", "this Android version has no such setting", null)
            return
        }
        try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${activity.packageName}"),
            )
            activity.startActivity(intent)
            result.success(null)
        } catch (error: Exception) {
            result.error("failed", error.message ?: error.javaClass.simpleName, null)
        }
    }

    private fun installApk(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("fileMissing", "no APK path was given", null)
            return
        }
        val apk = File(path)
        if (!apk.isFile || apk.length() == 0L) {
            result.error("fileMissing", "the downloaded APK is missing or empty", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()
        ) {
            result.error("permissionDenied", "the app may not install packages", null)
            return
        }
        if (signatureConflict(apk) == true) {
            result.error(
                "signatureMismatch",
                "the APK is signed with a different key than the installed app",
                null,
            )
            return
        }
        try {
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileprovider",
                apk,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, MIME_TYPE_APK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(intent)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("noInstaller", "no package installer accepted the APK", null)
        } catch (error: IllegalArgumentException) {
            result.error("fileMissing", "the APK is outside the shared cache directory", null)
        } catch (error: Exception) {
            result.error("failed", error.message ?: error.javaClass.simpleName, null)
        }
    }

    /**
     * Whether the APK's signing certificate differs from the installed app's,
     * or null when Android cannot compare them (for example a package the
     * archive parser rejects).
     *
     * A mismatch is the one install failure the user cannot work around in the
     * system dialog except by uninstalling the old app, so it is reported
     * before the installer opens and the About page explains the uninstall.
     */
    @Suppress("DEPRECATION")
    private fun signatureConflict(apk: File): Boolean? {
        return try {
            val manager = activity.packageManager
            val flags = PackageManager.GET_SIGNATURES
            val archive = manager.getPackageArchiveInfo(apk.path, flags) ?: return null
            val installed = manager.getPackageInfo(activity.packageName, flags)
            val expected = installed.signatures ?: return null
            val actual = archive.signatures ?: return null
            // A v2/v3-only archive can parse without a v1 signature list; that
            // is "cannot compare", not "different key". The installer still
            // rejects a real mismatch with its own message, so falling through
            // is safe.
            if (expected.isEmpty() || actual.isEmpty()) return null
            expected.size != actual.size ||
                expected.indices.any { index ->
                    !expected[index].toByteArray().contentEquals(actual[index].toByteArray())
                }
        } catch (error: Exception) {
            null
        }
    }
}
