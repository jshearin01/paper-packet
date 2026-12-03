package dev.paperpacket.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.util.concurrent.Executors

/**
 * Storage Access Framework bridge (channel "packet/saf") — the OneDrive
 * import/export path (spec 4.1, SAF source).
 *
 * The user grants this app a persisted read/write tree grant to the
 * `TabletPacket` folder inside the OneDrive app's DocumentsProvider,
 * once, via ACTION_OPEN_DOCUMENT_TREE. After that, all packet traffic
 * flows through ContentResolver against that provider: the OneDrive app
 * itself handles sign-in, conditional access, download and upload. The
 * app never sees a credential and never talks to a cloud API.
 *
 * SAF has no path API, so a relative path ("Out/<packet_id>/file") is
 * resolved by walking child listings segment by segment. All blocking
 * IO runs on a single background executor; results are posted back on
 * the main thread, matching MainActivity's other channels.
 *
 * v1.9.10 adds one-shot document operations for the browser-download
 * flow: pickFile (ACTION_OPEN_DOCUMENT, a zip the user downloaded),
 * readDocument (copy it to a local file at once — the grant is
 * one-shot, nothing is persisted), createDocument (ACTION_CREATE_DOCUMENT
 * for saving a return zip to Downloads) and writeDocument. pickFile
 * takes an optional mimeType argument (default application/zip); the
 * Personal packet builder picks application/pdf through it.
 *
 * Error codes (Dart maps them in sync/saf_channel.dart):
 *   not_found       — a path segment does not exist under the tree
 *   io_error        — stream/provider failure, create/delete failure
 *   permission_lost — SecurityException: the grant is gone or revoked
 *   busy            — a tree pick is already in flight
 */
class SafBridge(private val activity: Activity) {

    private val io = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingPick: MethodChannel.Result? = null

    companion object {
        const val REQUEST_PICK_TREE = 9021
        const val REQUEST_PICK_FILE = 9022
        const val REQUEST_CREATE_DOCUMENT = 9023
        // Not const: initialized from the Android constant at runtime.
        private val DIR_MIME = DocumentsContract.Document.MIME_TYPE_DIR
    }

    private data class Child(
        val docId: String,
        val name: String,
        val mime: String,
        val size: Long
    ) {
        val isDir: Boolean get() = mime == DIR_MIME
    }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "packet/saf").setMethodCallHandler { call, result ->
            when (call.method) {
                "pickTree" -> pickTree(result)
                "pickFile" -> pickFile(result,
                    call.argument<String>("mimeType") ?: "application/zip")
                "documentName" -> io.execute {
                    runOp(result) {
                        val uri = uriArg(call.argument("uri"))
                        documentName(uri)
                    }
                }
                "readDocument" -> io.execute {
                    runOp(result) {
                        val uri = uriArg(call.argument("uri"))
                        val destPath = call.argument<String>("destPath")
                            ?: throw IllegalArgumentException("destPath missing")
                        copyUriToFile(uri, File(destPath))
                    }
                }
                "createDocument" -> createDocument(result,
                    call.argument<String>("fileName") ?: "packet_return.zip")
                "writeDocument" -> io.execute {
                    runOp(result) {
                        val uri = uriArg(call.argument("uri"))
                        val srcPath = call.argument<String>("srcPath")
                            ?: throw IllegalArgumentException("srcPath missing")
                        val src = File(srcPath)
                        if (!src.isFile) throw NotFoundException(
                            "local source missing: ${src.path}")
                        writeUriFromFile(uri, src)
                    }
                }
                "listChildren" -> io.execute {
                    runOp(result) {
                        val treeUri = uriArg(call.argument("treeUri"))
                        val docId = resolveDocId(treeUri, relArg(call))
                            ?: throw NotFoundException(relArg(call))
                        listChildrenOf(treeUri, docId).map { child ->
                            mapOf(
                                "name" to child.name,
                                "isDirectory" to child.isDir,
                                "size" to child.size
                            )
                        }
                    }
                }
                "readFile" -> io.execute {
                    runOp(result) {
                        val treeUri = uriArg(call.argument("treeUri"))
                        val rel = relArg(call)
                        val destPath = call.argument<String>("destPath")
                            ?: throw IllegalArgumentException("destPath missing")
                        val docId = resolveDocId(treeUri, rel)
                            ?: throw NotFoundException(rel)
                        copyFromProvider(treeUri, docId, File(destPath))
                    }
                }
                "writeFile" -> io.execute {
                    runOp(result) {
                        val treeUri = uriArg(call.argument("treeUri"))
                        val rel = relArg(call)
                        val srcPath = call.argument<String>("srcPath")
                            ?: throw IllegalArgumentException("srcPath missing")
                        writeToProvider(treeUri, rel, File(srcPath))
                    }
                }
                "exists" -> io.execute {
                    runOp(result) {
                        val treeUri = uriArg(call.argument("treeUri"))
                        resolveDocId(treeUri, relArg(call)) != null
                    }
                }
                "deleteFile" -> io.execute {
                    runOp(result) {
                        val treeUri = uriArg(call.argument("treeUri"))
                        val rel = relArg(call)
                        val docId = resolveDocId(treeUri, rel)
                            ?: throw NotFoundException(rel)
                        DocumentsContract.deleteDocument(
                            activity.contentResolver, docUri(treeUri, docId))
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    // --- tree picking -------------------------------------------------------

    private fun pickTree(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "A folder pick is already in progress", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
        )
        activity.startActivityForResult(intent, REQUEST_PICK_TREE)
    }

    private fun pickFile(result: MethodChannel.Result, mimeType: String) {
        if (pendingPick != null) {
            result.error("busy", "A file pick is already in progress", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mimeType)
        activity.startActivityForResult(intent, REQUEST_PICK_FILE)
    }

    /** Display name (file name) of a document URI, or null. */
    private fun documentName(uri: Uri): String? {
        val projection = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
        activity.contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val col = cursor.getColumnIndex(
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                if (col >= 0 && !cursor.isNull(col)) return cursor.getString(col)
            }
        }
        return null
    }

    private fun createDocument(result: MethodChannel.Result, fileName: String) {
        if (pendingPick != null) {
            result.error("busy", "A file pick is already in progress", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/zip")
            .putExtra(Intent.EXTRA_TITLE, fileName)
        activity.startActivityForResult(intent, REQUEST_CREATE_DOCUMENT)
    }

    /** Returns true when the result belonged to one of this bridge's picks. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK_TREE &&
            requestCode != REQUEST_PICK_FILE &&
            requestCode != REQUEST_CREATE_DOCUMENT) return false
        val result = pendingPick ?: return true
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null) // user cancelled — not an error
            return true
        }
        // Only the tree pick is persisted; a picked file / created
        // document is copied or written immediately, while its
        // one-shot grant is live.
        if (requestCode != REQUEST_PICK_TREE) {
            result.success(uri.toString())
            return true
        }
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
            result.success(uri.toString())
        } catch (e: SecurityException) {
            result.error("permission_lost",
                "Could not persist the folder grant: ${e.message}", null)
        }
        return true
    }

    // --- path resolution ------------------------------------------------------

    private fun uriArg(value: String?): Uri =
        value?.let { Uri.parse(it) }
            ?: throw IllegalArgumentException("treeUri missing")

    private fun relArg(call: io.flutter.plugin.common.MethodCall): String =
        call.argument<String>("relPath") ?: ""

    private fun docUri(treeUri: Uri, docId: String): Uri =
        DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)

    private fun childrenUri(treeUri: Uri, docId: String): Uri =
        DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)

    private fun listChildrenOf(treeUri: Uri, docId: String): List<Child> {
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE
        )
        val out = ArrayList<Child>()
        activity.contentResolver.query(
            childrenUri(treeUri, docId), projection, null, null, null
        )?.use { cursor ->
            val idCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            while (cursor.moveToNext()) {
                out.add(
                    Child(
                        docId = cursor.getString(idCol),
                        name = cursor.getString(nameCol) ?: "",
                        mime = cursor.getString(mimeCol) ?: "",
                        size = if (sizeCol >= 0 && !cursor.isNull(sizeCol))
                            cursor.getLong(sizeCol) else -1L
                    )
                )
            }
        } ?: throw IllegalStateException("provider returned no cursor")
        return out
    }

    private fun segments(relPath: String): List<String> =
        relPath.split('/').filter { it.isNotEmpty() && it != "." && it != ".." }

    /** Resolve relPath to a document id, or null when any segment is absent. */
    private fun resolveDocId(treeUri: Uri, relPath: String): String? {
        var current = DocumentsContract.getTreeDocumentId(treeUri)
        for (segment in segments(relPath)) {
            val child = listChildrenOf(treeUri, current)
                .firstOrNull { it.name == segment } ?: return null
            current = child.docId
        }
        return current
    }

    /** Walk to the parent directory of relPath, creating missing dirs. */
    private fun resolveParentCreating(treeUri: Uri, relPath: String): Pair<String, String> {
        val parts = segments(relPath)
        require(parts.isNotEmpty()) { "relPath names no file: '$relPath'" }
        var current = DocumentsContract.getTreeDocumentId(treeUri)
        for (segment in parts.dropLast(1)) {
            val existing = listChildrenOf(treeUri, current)
                .firstOrNull { it.name == segment }
            current = when {
                existing == null -> createDir(treeUri, current, segment)
                existing.isDir -> existing.docId
                else -> throw IllegalStateException(
                    "'$segment' exists and is not a directory")
            }
        }
        return current to parts.last()
    }

    private fun createDir(treeUri: Uri, parentDocId: String, name: String): String {
        val created = DocumentsContract.createDocument(
            activity.contentResolver, docUri(treeUri, parentDocId), DIR_MIME, name)
            ?: throw IllegalStateException("createDocument(dir '$name') returned null")
        return DocumentsContract.getDocumentId(created)
    }

    // --- file IO --------------------------------------------------------------

    /** Copy any content URI (a picked document) to a local file. */
    private fun copyUriToFile(uri: Uri, dest: File): Long {
        dest.parentFile?.mkdirs()
        val input = activity.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("provider returned no input stream")
        var total = 0L
        input.use { stream ->
            dest.outputStream().use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = stream.read(buffer)
                    if (read < 0) break
                    out.write(buffer, 0, read)
                    total += read
                }
            }
        }
        return total
    }

    /** Copy a local file into a content URI (a created document). */
    private fun writeUriFromFile(uri: Uri, src: File): Long {
        var total = 0L
        val output = activity.contentResolver.openOutputStream(uri, "wt")
            ?: throw IllegalStateException("provider returned no output stream")
        output.use { stream ->
            FileInputStream(src).use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    stream.write(buffer, 0, read)
                    total += read
                }
            }
        }
        return total
    }

    private fun copyFromProvider(treeUri: Uri, docId: String, dest: File): Long {
        dest.parentFile?.mkdirs()
        val input = activity.contentResolver.openInputStream(docUri(treeUri, docId))
            ?: throw IllegalStateException("provider returned no input stream")
        var total = 0L
        input.use { stream ->
            dest.outputStream().use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = stream.read(buffer)
                    if (read < 0) break
                    out.write(buffer, 0, read)
                    total += read
                }
            }
        }
        return total
    }

    private fun writeToProvider(treeUri: Uri, relPath: String, src: File): Long {
        if (!src.isFile) throw NotFoundException("local source missing: ${src.path}")
        val (parentDocId, name) = resolveParentCreating(treeUri, relPath)
        // Replace, never duplicate: an existing file child with this name
        // is deleted first (some providers would otherwise create a
        // "name (1)" sibling). Byte-for-byte re-export is idempotent.
        val existing = listChildrenOf(treeUri, parentDocId)
            .firstOrNull { it.name == name }
        if (existing != null) {
            if (existing.isDir) {
                throw IllegalStateException("'$name' exists as a directory")
            }
            DocumentsContract.deleteDocument(
                activity.contentResolver, docUri(treeUri, existing.docId))
        }
        val mime = mimeFor(name)
        val created = DocumentsContract.createDocument(
            activity.contentResolver, docUri(treeUri, parentDocId), mime, name)
            ?: throw IllegalStateException("createDocument('$name') returned null")
        var total = 0L
        val output = activity.contentResolver.openOutputStream(created, "wt")
            ?: throw IllegalStateException("provider returned no output stream")
        output.use { stream ->
            FileInputStream(src).use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    stream.write(buffer, 0, read)
                    total += read
                }
            }
        }
        return total
    }

    private fun mimeFor(name: String): String = when {
        name.endsWith(".md", ignoreCase = true) -> "text/markdown"
        name.endsWith(".json", ignoreCase = true) -> "application/json"
        name.endsWith(".pdf", ignoreCase = true) -> "application/pdf"
        name.endsWith(".zip", ignoreCase = true) -> "application/zip"
        name.endsWith(".png", ignoreCase = true) -> "image/png"
        name.endsWith(".txt", ignoreCase = true) -> "text/plain"
        else -> "application/octet-stream"
    }

    // --- result plumbing -------------------------------------------------------

    private class NotFoundException(path: String) :
        Exception("not found under the granted tree: '$path'")

    private fun runOp(result: MethodChannel.Result, op: () -> Any?) {
        val outcome: Any? = try {
            op()
        } catch (e: NotFoundException) {
            mainHandler.post { result.error("not_found", e.message, null) }
            return
        } catch (e: FileNotFoundException) {
            mainHandler.post { result.error("not_found", e.message, null) }
            return
        } catch (e: SecurityException) {
            mainHandler.post { result.error("permission_lost", e.message, null) }
            return
        } catch (e: Exception) {
            mainHandler.post { result.error("io_error", e.message, null) }
            return
        }
        mainHandler.post { result.success(outcome) }
    }
}
