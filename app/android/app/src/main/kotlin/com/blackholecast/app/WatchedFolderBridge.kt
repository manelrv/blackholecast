package com.blackholecast.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * The Android watched folder (lib/state/watched_folder.dart, T7): the user
 * picks a folder with the system tree picker, the app keeps a persisted read
 * permission for it, lists its files and copies new audio out.
 *
 * Method channel `blackholecast/watched_folder`, Dart -> native:
 * - `pick`: ACTION_OPEN_DOCUMENT_TREE. Answers `{uri, name}` after taking the
 *   persistable read permission, or null when the user cancels.
 * - `list(uri)`: `[{id, name, lastModified}]` of the files directly inside the
 *   folder (no subfolders, no virtual documents). Errors: `revoked` (no
 *   persisted read permission any more), `missing` (the folder is gone).
 * - `stage({uri, id})`: copies one document to a scratch file (AudioIntake)
 *   and answers its path. Errors: `revoked` (the grant is gone: the whole watch
 *   is over), `tooLarge` (the file alone is over the copy limits), `busy` (the shared
 *   scratch room is full: try again later) and `unreadable` (this document only). The document URI is built *under the tree*, so the
 *   system only grants what is inside the folder the user chose.
 * - `release(uri)`: gives back the persisted permission.
 *
 * Everything from Dart is checked again here: the URI must be a document tree
 * URI and one the app holds a persisted read permission for. Listing and
 * copying run on one background thread.
 */
class WatchedFolderBridge(private val activity: Activity) {
    private var pendingPick: MethodChannel.Result? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun attach(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> pick(result)
                    "list" -> {
                        val tree = treeUri(call.arguments as? String)
                        if (tree == null) result.error("missing", "not a folder", null)
                        else background(result) { list(tree) }
                    }
                    "stage" -> {
                        val args = call.arguments as? Map<*, *>
                        val tree = treeUri(args?.get("uri") as? String)
                        val id = args?.get("id") as? String
                        if (tree == null || id.isNullOrEmpty()) {
                            result.error("missing", "bad arguments", null)
                        } else {
                            background(result) { stage(tree, id) }
                        }
                    }
                    "release" -> {
                        treeUri(call.arguments as? String)?.let { release(it) }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("pick_failed", "a picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
        )
        try {
            pendingPick = result
            activity.startActivityForResult(intent, REQUEST_PICK)
        } catch (e: ActivityNotFoundException) {
            pendingPick = null
            result.error("pick_failed", "no folder picker", null)
        }
    }

    /** Called from MainActivity.onActivityResult; true when it was ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK) return false
        val result = pendingPick ?: return true
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        if (!DocumentsContract.isTreeUri(uri)) {
            result.error("pick_failed", "not a folder", null)
            return true
        }
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
        } catch (e: Exception) {
            result.error("pick_failed", "no permission", null)
            return true
        }
        val name = displayName(activity, uri) ?: uri.lastPathSegment ?: "folder"
        result.success(mapOf("uri" to uri.toString(), "name" to name))
        return true
    }

    /** [value] as a tree URI the app may read, else null. */
    private fun treeUri(value: String?): Uri? {
        if (value.isNullOrEmpty()) return null
        val uri = Uri.parse(value)
        return if (uri.scheme == "content" && DocumentsContract.isTreeUri(uri)) uri else null
    }

    private fun hasPermission(tree: Uri): Boolean =
        activity.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission }

    private fun release(tree: Uri) {
        try {
            activity.contentResolver.releasePersistableUriPermission(
                tree, Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
        } catch (e: Exception) {
            // Already released.
        }
    }

    private fun list(tree: Uri): List<Map<String, Any>> {
        if (!hasPermission(tree)) throw FolderException("revoked")
        val resolver = activity.contentResolver
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        try {
            // The folder itself: gone when it has no row.
            val root = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)
            val exists = resolver.query(
                root, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null
            )?.use { it.moveToFirst() } ?: false
            if (!exists) throw FolderException("missing")
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, rootId)
            val out = mutableListOf<Map<String, Any>>()
            resolver.query(
                children,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                    DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                    DocumentsContract.Document.COLUMN_FLAGS,
                ),
                null, null, null
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val mime = cursor.getString(2)
                    val flags = cursor.getInt(4)
                    // One level only; a virtual document has no bytes to copy.
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                    if (flags and DocumentsContract.Document.FLAG_VIRTUAL_DOCUMENT != 0) continue
                    val id = cursor.getString(0) ?: continue
                    val name = cursor.getString(1) ?: continue
                    out.add(
                        mapOf(
                            "id" to id,
                            "name" to name,
                            "lastModified" to (if (cursor.isNull(3)) 0L else cursor.getLong(3)),
                        )
                    )
                }
            } ?: throw FolderException("missing")
            return out
        } catch (e: FolderException) {
            throw e
        } catch (e: SecurityException) {
            throw FolderException("revoked")
        } catch (e: Exception) {
            throw FolderException("missing")
        }
    }

    private fun stage(tree: Uri, documentId: String): String {
        if (!hasPermission(tree)) throw FolderException("revoked")
        // Under the tree: the provider refuses a document outside it.
        val document = DocumentsContract.buildDocumentUriUsingTree(tree, documentId)
        try {
            return AudioIntake.copy(activity, document).path
        } catch (e: ScratchBudget.TooLarge) {
            // Only the shared scratch room was full: this file is tried again
            // at a later scan (`busy`); one over the limits alone never fits.
            throw FolderException(if (e.transient) "busy" else "tooLarge")
        } catch (e: SecurityException) {
            throw FolderException("revoked")
        } catch (e: Exception) {
            // Only this document: gone since the listing, or not readable.
            throw FolderException("unreadable")
        }
    }

    private fun displayName(context: Context, tree: Uri): String? = try {
        val doc = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        context.contentResolver.query(
            doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null
        )?.use { if (it.moveToFirst()) it.getString(0) else null }
    } catch (e: Exception) {
        null
    }

    private class FolderException(val code: String) : Exception(code)

    private fun background(result: MethodChannel.Result, work: () -> Any) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: FolderException) {
                main.post { result.error(e.code, e.code, null) }
            } catch (e: Exception) {
                main.post { result.error("unreadable", "unreadable", null) }
            }
        }
    }

    companion object {
        const val CHANNEL = "blackholecast/watched_folder"
        private const val REQUEST_PICK = 0x5746
    }
}
