package io.github.dshu.easy_dsh

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The native side of optional background running: the foreground-service
 * hand-off and the two Android permissions the keep-alive needs.
 *
 * The permission belongs to the whole app, not to a DSH: enabling it holds the
 * app process and starts no server. The service also holds a CPU wake lock
 * only while a local `dsh web` server runs, which Dart asks for through
 * `holdCpu` on `activate`.
 *
 * The Dart side is `ChannelBackgroundRunPlatform` in
 * `lib/src/background/background_run_platform.dart`; it treats a missing
 * channel as unsupported, so a desktop build never reaches this class.
 *
 * Permission requests suspend their Dart call until the system answers.
 * [MainActivity] forwards `onRequestPermissionsResult`, `onActivityResult` and
 * `onResume` back here. `onResume` is the last-resort completion: the battery
 * optimisation dialog (and some OEM notification toggles) does not reliably
 * report a result, and a Dart future that never completes would leave the
 * management screen busy forever.
 */
internal class BackgroundRunChannel(private val activity: Activity) {
    companion object {
        /** The channel the Dart side talks on. */
        const val CHANNEL_NAME = "easy_dsh/background"

        /** Request code for the Android 13+ notification permission dialog. */
        private const val REQUEST_NOTIFICATIONS = 4801

        /** Request code for the battery-optimisation exemption dialog. */
        private const val REQUEST_BATTERY_EXEMPTION = 4802
    }

    /** The suspended Dart call waiting for the notification permission answer. */
    private var notificationsResult: MethodChannel.Result? = null

    /** The suspended Dart call waiting for the battery dialog to close. */
    private var batteryResult: MethodChannel.Result? = null

    /** Registers the channel handler on [engine]. */
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(status())
                    "requestNotifications" -> requestNotifications(result)
                    "requestBatteryExemption" -> requestBatteryExemption(result)
                    "openBatterySettings" -> openBatterySettings(result)
                    "activate" -> activate(call, result)
                    "deactivate" -> deactivate(result)
                    else -> result.notImplemented()
                }
            }
    }

    /** Completes a suspended notification request; called by MainActivity. */
    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_NOTIFICATIONS) return
        completeNotifications()
    }

    /** Completes a suspended battery request; called by MainActivity. */
    fun onActivityResult(requestCode: Int) {
        if (requestCode != REQUEST_BATTERY_EXEMPTION) return
        completeBattery()
    }

    /**
     * Completes anything a lifecycle callback did not answer.
     *
     * Called by MainActivity on every resume, after [onRequestPermissionsResult]
     * and [onActivityResult] had their chance. Only a request that is still
     * pending is completed, so returners never complete twice.
     */
    fun onResume() {
        if (notificationsResult != null) completeNotifications()
        if (batteryResult != null) completeBattery()
    }

    /**
     * The snapshot the Dart controller reads.
     *
     * `authorized` says whether a foreground service may be started at all,
     * which on Android is a question of install-time service permissions
     * ([BackgroundRunService] declares them) and the foreground-visible start
     * the channel guarantees, so it is always true here. It deliberately does
     * not include the notification permission: Android 13+ runs the service
     * with its notification hidden when that permission is denied, and
     * `notificationsGranted` is the UI hint for that case instead of a switch
     * that silently prevents background running.
     */
    private fun status(): Map<String, Any> {
        val notifications = notificationsGranted()
        val power = activity.getSystemService(PowerManager::class.java)
        return mapOf(
            "supported" to true,
            "authorized" to true,
            "notificationsGranted" to notifications,
            "batteryUnrestricted" to
                (power?.isIgnoringBatteryOptimizations(activity.packageName) == true),
        )
    }

    /**
     * Whether notifications may be posted: the runtime permission on Android
     * 13+, and the app's notification toggle everywhere.
     */
    private fun notificationsGranted(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        val manager = activity.getSystemService(NotificationManager::class.java)
        return manager?.areNotificationsEnabled() == true
    }

    /** Whether the app already has an unrestricted battery exemption. */
    private fun isBatteryUnrestricted(): Boolean {
        val power = activity.getSystemService(PowerManager::class.java) ?: return false
        return power.isIgnoringBatteryOptimizations(activity.packageName)
    }

    /**
     * Requests the notification permission, suspending the Dart call until the
     * system answers. Returns whether notifications are granted.
     */
    private fun requestNotifications(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // Before Android 13 there is no runtime permission; the app-level
            // toggle is the only control and only system settings can re-enable
            // it. Report the state after opening the page; the Dart call
            // returns now and the UI re-reads the status on resume.
            val granted = notificationsGranted()
            if (!granted) openNotificationSettings()
            result.success(granted)
            return
        }
        if (notificationsGranted()) {
            result.success(true)
            return
        }
        if (notificationsResult != null) {
            result.error("busy", "a notification permission request is already open", null)
            return
        }
        notificationsResult = result
        activity.requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_NOTIFICATIONS,
        )
    }

    /**
     * Asks Android for the battery-optimisation exemption.
     *
     * The dialog usually reports back through `onActivityResult`, but device
     * builds exist that never deliver it; the request then completes on the
     * next resume with the state read from [PowerManager]. Either way the
     * caller gets the truth as of when the dialog left the screen.
     */
    private fun requestBatteryExemption(result: MethodChannel.Result) {
        if (isBatteryUnrestricted()) {
            result.success(true)
            return
        }
        if (batteryResult != null) {
            result.error("busy", "a battery-optimisation request is already open", null)
            return
        }
        batteryResult = result
        val direct = Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.parse("package:${activity.packageName}"),
        )
        try {
            activity.startActivityForResult(direct, REQUEST_BATTERY_EXEMPTION)
            return
        } catch (error: RuntimeException) {
            // Some builds strip the direct dialog as a policy decision or
            // through a device policy; fall back to the settings list and
            // answer with the state we have.
            batteryResult = null
        }
        openBatterySettingsPage()
        result.success(isBatteryUnrestricted())
    }

    /** Opens the battery-optimisation pages; answers false when none opens. */
    private fun openBatterySettings(result: MethodChannel.Result) {
        result.success(openBatterySettingsPage())
    }

    /**
     * Opens the per-app page where battery use is unrestricted.
     *
     * The direct exemption page comes first: on vivo (and some other OEM
     * builds) it is the "后台耗电" screen with the "允许后台耗电" choice, which
     * is the switch the user actually needs. The list of optimised apps and
     * the app's details page are fallbacks, where the same choice lives on
     * every Android generation, so the button never does nothing.
     */
    private fun openBatterySettingsPage(): Boolean {
        val packageUri = Uri.parse("package:${activity.packageName}")
        val candidates = listOf(
            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, packageUri),
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri),
        )
        for (intent in candidates) {
            try {
                activity.startActivity(intent)
                return true
            } catch (error: RuntimeException) {
                // Try the next page; some OEM settings activities are not
                // exported, and older builds lack the modern one.
            }
        }
        return false
    }

    /** Opens the app's notification settings page (pre-Android 13 fallback). */
    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:${activity.packageName}"))
        }
        try {
            activity.startActivity(intent)
        } catch (error: RuntimeException) {
            // Nothing to open; the status still reports the truth.
        }
    }

    /**
     * Starts (or updates) the foreground service.
     *
     * `holdCpu` asks the service to keep a wake lock for a running local `dsh
     * web` server; no server is started here, and the app-wide keep-alive does
     * not need one. The call returns once the service was asked to start; the
     * service's own `startForeground` happens asynchronously in
     * `onStartCommand`, so a refusal there cannot reach Dart. That is
     * acceptable: the next `status` or lifecycle event retries, and the
     * notification is only a receipt for a service the system accepted.
     */
    private fun activate(call: MethodCall, result: MethodChannel.Result) {
        val title = call.argument<String>("title").orEmpty()
        val body = call.argument<String>("body").orEmpty()
        val holdCpu = call.argument<Boolean>("holdCpu") == true
        try {
            BackgroundRunService.start(activity, title, body, holdCpu)
            result.success(null)
        } catch (error: RuntimeException) {
            // ForegroundServiceStartNotAllowedException (Android 12+) and a
            // missing declaration both land here.
            result.error("background", error.message ?: error.javaClass.simpleName, null)
        }
    }

    /** Stops the foreground service; stopping one that is not running is fine. */
    private fun deactivate(result: MethodChannel.Result) {
        try {
            BackgroundRunService.stop(activity)
            result.success(null)
        } catch (error: RuntimeException) {
            result.error("background", error.message ?: error.javaClass.simpleName, null)
        }
    }

    private fun completeNotifications() {
        val result = notificationsResult ?: return
        notificationsResult = null
        result.success(notificationsGranted())
    }

    private fun completeBattery() {
        val result = batteryResult ?: return
        batteryResult = null
        result.success(isBatteryUnrestricted())
    }
}
