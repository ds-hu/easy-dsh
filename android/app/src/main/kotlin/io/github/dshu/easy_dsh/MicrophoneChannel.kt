package io.github.dshu.easy_dsh

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The Android side of the WebView microphone permission.
 *
 * The in-app Harness may ask for the microphone (voice input); the Dart policy
 * in `lib/src/ui/browser/microphone.dart` only asks this channel after it has
 * checked that the request comes from the page's own origin and is for audio
 * only. This class suspends the Dart call until the system has answered
 * [Manifest.permission.RECORD_AUDIO]; a denial is a normal `false`, not an
 * error, so the WebView request is denied rather than left hanging.
 *
 * The manifest also declares `MODIFY_AUDIO_SETTINGS`, a normal install-time
 * permission: WebView's audio manager refuses to open a capture device
 * without it, and the failure surfaces as `NotReadableError: Could not start
 * audio source` before any `AudioRecord` exists. `RECORD_AUDIO` alone is not
 * enough even after the user allows it.
 *
 * [MainActivity] forwards `onRequestPermissionsResult` and `onResume` here.
 * `onResume` is the last-resort completion for builds that dismiss the dialog
 * without delivering a result.
 */
internal class MicrophoneChannel(private val activity: Activity) {
    companion object {
        /** The channel the Dart side talks on. */
        const val CHANNEL_NAME = "easy_dsh/microphone"

        /** Request code for the recording-permission dialog. */
        private const val REQUEST_MICROPHONE = 4901
    }

    /** The suspended Dart call waiting for the system's answer. */
    private var pending: MethodChannel.Result? = null

    /** Registers the channel handler on [engine]. */
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensurePermission" -> ensurePermission(result)
                    else -> result.notImplemented()
                }
            }
    }

    /** Completes a suspended request; called by MainActivity. */
    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_MICROPHONE) return
        complete()
    }

    /** Completes a request the permission callback did not answer. */
    fun onResume() {
        if (pending != null) complete()
    }

    private fun ensurePermission(result: MethodChannel.Result) {
        if (granted()) {
            result.success(true)
            return
        }
        if (pending != null) {
            result.error("busy", "a microphone permission request is already open", null)
            return
        }
        pending = result
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.RECORD_AUDIO),
                REQUEST_MICROPHONE,
            )
        } catch (error: RuntimeException) {
            // A state that cannot show a dialog (for example the activity is
            // gone) is a denial; the page can ask again next time.
            pending = null
            result.success(false)
        }
    }

    private fun complete() {
        val result = pending ?: return
        pending = null
        result.success(granted())
    }

    private fun granted(): Boolean =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
}
