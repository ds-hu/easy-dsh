package io.github.dshu.easy_dsh

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * The native side of saving a file the Harness page downloaded.
 *
 * The Dart side (`AndroidDownloadSink` in
 * `lib/src/downloads/platform_download_sink.dart`) writes the transfer to a
 * temporary file in the app cache and asks this channel to put it where the
 * user can find it. On Android 10+ the copy goes into the shared Downloads
 * folder through MediaStore, so the system Downloads app and any file manager
 * list it without a storage permission. Below Android 10 the shared folder
 * would need `WRITE_EXTERNAL_STORAGE`, which this app does not ask for; the
 * file goes into the app's own external files directory instead and the answer
 * says so, so the Dart side can tell the user where it is.
 *
 * The copy runs on one worker thread: a downloaded file can be large, and the
 * platform channel's handler runs on the main thread.
 */
internal class DownloadChannel(private val context: Context) {
    companion object {
        /** The channel the Dart side talks on. */
        const val CHANNEL_NAME = "easy_dsh/download"

        private const val DEFAULT_MIME_TYPE = "application/octet-stream"
        private const val FALLBACK_NAME = "download"
    }

    /** Copies one file at a time; a second download waits its turn. */
    private val worker: ExecutorService = Executors.newSingleThreadExecutor()

    /** Answers Dart on the platform channel's own thread. */
    private val main = Handler(Looper.getMainLooper())

    /** Registers the channel handler on [engine]. */
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> save(
                        call.argument<String>("path"),
                        call.argument<String>("name"),
                        call.argument<String>("mimeType"),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun save(
        path: String?,
        name: String?,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (path.isNullOrEmpty()) {
            result.error("fileMissing", "no temporary file was given", null)
            return
        }
        val source = File(path)
        if (!source.isFile) {
            result.error("fileMissing", "the temporary download is missing", null)
            return
        }
        val safeName = sanitize(name)
        val type = mimeType?.takeIf { it.isNotBlank() } ?: DEFAULT_MIME_TYPE
        worker.execute {
            try {
                val answer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    saveToDownloads(source, safeName, type)
                } else {
                    saveToAppStorage(source, safeName)
                }
                main.post { result.success(answer) }
            } catch (error: Exception) {
                main.post {
                    result.error(
                        "failed",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    )
                }
            }
        }
    }

    /**
     * Writes [source] into the shared Downloads folder, where MediaStore gives
     * it a unique display name if [name] is taken.
     */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun saveToDownloads(
        source: File,
        name: String,
        mimeType: String,
    ): Map<String, Any> {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            // `Download` is the shared Downloads folder's real name on every
            // locale; the system UI shows its own translation of it.
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("MediaStore refused the file")
        try {
            val output = resolver.openOutputStream(uri)
                ?: throw IOException("MediaStore opened no stream")
            output.use { stream ->
                source.inputStream().use { input -> input.copyTo(stream) }
            }
            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
        } catch (error: Exception) {
            // Never leave a pending row behind: it would be invisible forever.
            resolver.delete(uri, null, null)
            throw error
        }
        return mapOf(
            "place" to "downloads",
            "name" to (displayName(uri) ?: name),
        )
    }

    /**
     * Writes [source] into the app's own external Download folder. Android 9
     * and older would need a storage permission for the shared folder, and
     * this app deliberately asks for none.
     */
    private fun saveToAppStorage(source: File, name: String): Map<String, Any> {
        val directory = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: throw IOException("this device has no external files directory")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IOException("the app's Download folder could not be created")
        }
        val target = uniqueFile(directory, name)
        source.inputStream().use { input ->
            target.outputStream().use { output -> input.copyTo(output) }
        }
        return mapOf("place" to "appStorage", "name" to target.name)
    }

    /** The display name MediaStore actually stored, after any rename. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun displayName(uri: Uri): String? = try {
        context.contentResolver
            .query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
    } catch (_: Exception) {
        null
    }

    /** [name] with a ` (1)`-style suffix, the way the platform's own saves behave. */
    private fun uniqueFile(directory: File, name: String): File {
        val candidate = File(directory, name)
        if (!candidate.exists()) return candidate
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val extension = if (dot > 0) name.substring(dot) else ""
        for (index in 1..999) {
            val next = File(directory, "$base ($index)$extension")
            if (!next.exists()) return next
        }
        throw IOException("too many files with the same name")
    }

    /**
     * One safe file name for the folder.
     *
     * The Dart side has already cleaned the name; this repeats the parts that
     * matter on a file system so a bug there cannot turn a download name into
     * a path or a name Android refuses.
     */
    private fun sanitize(raw: String?): String {
        var name = (raw ?: "").trim()
        name = name.replace(Regex("[/\\\\]"), "_")
        name = name.replace(Regex("[\\x00-\\x1f<>:\"|?*]"), "_")
        name = name.trim('.', ' ')
        if (name.isEmpty()) return FALLBACK_NAME
        if (Regex(
                "^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\\.|$)",
                RegexOption.IGNORE_CASE,
            ).containsMatchIn(name)
        ) {
            name = "_$name"
        }
        return name
    }
}
