package io.github.dshu.easy_dsh

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The only native code the Android local deployment needs.
 *
 * The PRoot runtime is executed by Dart with `Process.start` from the app's
 * native library directory (see `lib/src/local/proot_runtime.dart`), so Dart
 * only has to ask where that directory is and which ABI this APK runs as. No
 * plugin and no additional JNI are involved.
 */
class MainActivity : FlutterActivity() {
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
    }
}
