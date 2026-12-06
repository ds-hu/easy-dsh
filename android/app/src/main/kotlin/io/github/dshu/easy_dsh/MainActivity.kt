package io.github.dshu.easy_dsh

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The Android native surface of Easy DSH.
 *
 * The local deployment asks where its PRoot runtime lives and which ABI this
 * APK is; the PRoot process itself is started by Dart (see
 * `lib/src/local/proot_runtime.dart`), so no plugin and no additional JNI are
 * involved. The About page's update flow is wired in [UpdateChannel], the
 * optional background-running foreground service in [BackgroundRunChannel],
 * saving a file the Harness page downloaded in [DownloadChannel], and the
 * WebView's microphone permission in [MicrophoneChannel].
 */
class MainActivity : FlutterActivity() {
    /** The background-running channel, kept to forward permission callbacks. */
    private var backgroundRun: BackgroundRunChannel? = null

    /** The WebView microphone channel, kept to forward the permission answer. */
    private var microphone: MicrophoneChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "easy_dsh/native",
        )
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "nativeLibraryDir" -> result.success(applicationInfo.nativeLibraryDir)
                    "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull())
                    else -> result.notImplemented()
                }
            }
        // The app-update channel: supported ABIs and the package-installer
        // hand-off. Kept on its own channel so the local deployment's native
        // surface above stays untouched.
        UpdateChannel(this).register(flutterEngine)
        // Optional background running. The channel holds the activity reference
        // because the two permission asks open system dialogs and their answers
        // have to come back to the waiting Dart call.
        backgroundRun = BackgroundRunChannel(this).also { it.register(flutterEngine) }
        // Saving a downloaded file: MediaStore into the shared Downloads
        // folder on Android 10+, the app's own external Download folder below.
        DownloadChannel(this).register(flutterEngine)
        // The microphone a Harness page asks its WebView for. The channel
        // suspends the Dart call until the system dialog answers.
        microphone = MicrophoneChannel(this).also { it.register(flutterEngine) }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        // Plugins get the callback through super; the background channel
        // completes its own suspended notification request.
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        backgroundRun?.onRequestPermissionsResult(requestCode)
        microphone?.onRequestPermissionsResult(requestCode)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // The battery-optimisation dialog is started with startActivityForResult;
        // its result code is useless on many builds, so the channel re-reads
        // the exemption itself (and onResume is the fallback completion).
        super.onActivityResult(requestCode, resultCode, data)
        backgroundRun?.onActivityResult(requestCode)
    }

    override fun onResume() {
        super.onResume()
        backgroundRun?.onResume()
        microphone?.onResume()
    }
}
