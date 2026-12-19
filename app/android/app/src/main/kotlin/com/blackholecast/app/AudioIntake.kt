package com.blackholecast.app

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * Scratch copies of audio that comes from outside the app: a file opened with
 * the app or shared to it (OpmlOpenBridge) and a document of the watched
 * folder (WatchedFolderBridge). Dart imports the copy into My files and
 * deletes it; the copy is the only thing Dart gets, never the content:// URI.
 *
 * Everything here treats the incoming name and URI as untrusted: the scratch
 * file name is random, never derived from the incoming name, and lives in
 * [DIR] inside the app's cache (Dart refuses any other path, see
 * `isIncomingAudioPath` in lib/domain/opml_files.dart).
 */
object AudioIntake {
    /** Must equal `incomingAudioDirName` in lib/domain/opml_files.dart. */
    const val DIR = "incoming_audio"

    /** Leftovers of a crash or a kill are removed after this long. */
    private const val STALE_MS = 24L * 60 * 60 * 1000

    private fun dir(context: Context): File =
        File(context.cacheDir, DIR).also { it.mkdirs() }

    /** Removes scratch copies a previous run left behind. */
    fun purgeStale(context: Context) {
        val cutoff = System.currentTimeMillis() - STALE_MS
        File(context.cacheDir, DIR).listFiles()?.forEach { file ->
            if (file.isFile && file.lastModified() < cutoff) file.delete()
        }
    }

    /**
     * The name the user knows [uri] by: the provider's display name, else the
     * last path segment, without any directory part. Informative only.
     */
    fun displayName(resolver: ContentResolver, uri: Uri, fallback: String): String {
        var name: String? = null
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) name = cursor.getString(0)
                }
        } catch (e: Exception) {
            // The name is only informative.
        }
        val raw = name ?: uri.lastPathSegment ?: fallback
        return raw.substringAfterLast('/').substringAfterLast('\\').ifBlank { fallback }
    }

    /**
     * Copies what [uri] points to into a new scratch file and returns it.
     * Throws (and leaves no partial file) when it cannot be read.
     */
    @Throws(IOException::class)
    fun copy(context: Context, uri: Uri): File {
        val target = File(dir(context), UUID.randomUUID().toString())
        try {
            val input = context.contentResolver.openInputStream(uri)
                ?: throw IOException("no stream")
            input.use { source -> target.outputStream().use { source.copyTo(it) } }
        } catch (e: Exception) {
            target.delete()
            if (e is IOException) throw e
            throw IOException(e)
        }
        return target
    }
}
