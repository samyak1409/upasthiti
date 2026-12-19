package com.samyak1409.upasthiti

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.provider.DocumentsContract
import android.os.Looper
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Storage Access Framework bridge used for backups.
 *
 * The user picks a folder once (e.g. a Google Drive-synced folder or
 * Documents); we keep a persistable permission for it, so automatic backups
 * can be written there later without asking again. Files written there
 * survive uninstalling the app.
 */
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickFolder" -> startPicker(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                ),
                REQ_FOLDER, result,
            )
            "pickFile" -> startPicker(
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*"),
                REQ_FILE, result,
            )
            "saveAs" -> {
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(call.argument<String>("mime")!!)
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")!!)
                // Start in the backup folder when possible (Android 8+).
                call.argument<String>("initialUri")?.let { tree ->
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            val t = Uri.parse(tree)
                            val doc = DocumentsContract.buildDocumentUriUsingTree(
                                t, DocumentsContract.getTreeDocumentId(t),
                            )
                            intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, doc)
                        } catch (_: Exception) {
                            // Not a valid tree any more: picker opens at its default.
                        }
                    }
                }
                if (pending != null) {
                    result.error("busy", "A file picker is already open.", null)
                } else {
                    pendingBytes = call.argument<ByteArray>("bytes")!!
                    startPicker(intent, REQ_SAVE, result)
                    if (pending == null) pendingBytes = null // picker failed to open
                }
            }
            "openFile" -> {
                val intent = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(Uri.parse(call.argument<String>("uri")!!),
                        call.argument<String>("mime")!!)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                try {
                    startActivity(intent)
                    result.success(true)
                } catch (e: ActivityNotFoundException) {
                    result.error("noapp", "No app on this phone can open this file.", null)
                } catch (e: Exception) {
                    result.error("open", e.message ?: "Could not open the file.", null)
                }
            }
            "folderName" -> background(result) {
                val dir = tree(call.argument("uri")!!)
                if (dir == null || !hasAccess(call.argument("uri")!!)) null else dir.name
            }
            "writeFile" -> background(result) {
                val uri: String = call.argument("uri")!!
                val name: String = call.argument("name")!!
                val bytes: ByteArray = call.argument("bytes")!!
                val dir = tree(uri) ?: throw IllegalStateException("Backup folder not found.")
                if (!hasAccess(uri)) throw IllegalStateException("No access to the backup folder.")
                writeReplacing(dir, name, bytes)
            }
            "listFiles" -> background(result) { listStrict(call.argument("uri")!!) }
            "readFile" -> background(result) {
                val file = tree(call.argument("uri")!!)?.findFile(call.argument("name")!!)
                file?.let {
                    contentResolver.openInputStream(it.uri).use { input ->
                        (input ?: throw IllegalStateException("Could not open the file.")).readBytes()
                    }
                }
            }
            "deleteFile" -> background(result) {
                tree(call.argument("uri")!!)?.findFile(call.argument("name")!!)?.delete() ?: false
            }
            "appVersion" -> result.success(
                packageManager.getPackageInfo(packageName, 0).versionName)
            "canInstall" -> result.success(canInstall())
            "openInstallSettings" -> {
                // "Install unknown apps" for this app; answers once the
                // user comes back (true if it is now allowed).
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    result.success(true)
                } else {
                    startPicker(
                        Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")),
                        REQ_INSTALL, result,
                    )
                }
            }
            "sha256" -> background(result) {
                val md = java.security.MessageDigest.getInstance("SHA-256")
                java.io.File(call.argument<String>("path")!!).inputStream().use { input ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        md.update(buf, 0, n)
                    }
                }
                md.digest().joinToString("") { "%02x".format(it) }
            }
            "installApk" -> {
                // Android itself asks for "Install unknown apps" the first
                // time, and refuses an APK not signed with the same key.
                val apk = java.io.File(call.argument<String>("path")!!)
                val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                val intent = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                try {
                    startActivity(intent)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("install", e.message ?: "Could not open the installer.", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Writes [bytes] as [name] in [dir] without ever leaving a half-written
     * file under the real name, whether or not the file already exists:
     *
     *   1. write the new data to "<name>.<stamp>.tmp" (old file untouched);
     *   2. if there is an old file, rename it to "<name>.<stamp>.old" (kept);
     *   3. rename the .tmp file to <name>;
     *   4. only then delete this name's leftovers.
     *
     * Storage that can't rename files is refused with an error on the very
     * first write, instead of risking an in-place overwrite later. If the
     * app is killed between steps 2 and 3, [recoverOrphans] later restores
     * the .old file (always complete: it was the previous good file).
     * octet-stream: providers never append or alter the extension.
     */
    /** Returns the content URI of the written file (to open it later). */
    private fun writeReplacing(dir: DocumentFile, name: String, bytes: ByteArray): String {
        recoverOrphans(dir)
        val existing = dir.findFile(name)
        val stamp = System.currentTimeMillis()
        val tmpName = "$name.$stamp.tmp"
        val tmp = dir.createFile(OCTET, tmpName)
            ?: throw IllegalStateException("Could not write to the backup folder.")
        try {
            writeTo(tmp, bytes)
        } catch (e: Exception) {
            tmp.delete() // incomplete; any old file is untouched
            throw e
        }
        if (existing != null && !existing.renameTo("$name.$stamp.old")) {
            tmp.delete()
            throw IllegalStateException(NO_RENAME)
        }
        if (!tmp.renameTo(name)) {
            existing?.renameTo(name) // put the old file back
            tmp.delete()
            throw IllegalStateException(NO_RENAME)
        }
        deleteLeftovers(dir, name)
        return tmp.uri.toString() // renamed: now the file's real name
    }

    /**
     * If the backup ("upasthiti-backup.json") is missing but a
     * "<name>.<stamp>.old" leftover exists, renames the newest .old back to
     * the real name. Only Upasthiti's own backup files are touched;
     * nothing else in the folder is ever renamed.
     */
    private fun recoverOrphans(dir: DocumentFile) {
        val files = dir.listFiles()
        val present = files.mapNotNull { it.name }.toSet()
        files
            .mapNotNull { f -> f.name?.let { OWN_OLD.matchEntire(it) }?.let { it to f } }
            .filter { (m, _) -> m.groupValues[1] !in present }
            .groupBy({ (m, _) -> m.groupValues[1] }) { (m, f) -> m.groupValues[2].toLong() to f }
            .forEach { (base, olds) -> olds.maxBy { it.first }.second.renameTo(base) }
    }

    /**
     * Deletes "<name>.<stamp>.tmp|old" leftovers of exactly [name] (files
     * this app created); only called once <name> holds the new data.
     */
    private fun deleteLeftovers(dir: DocumentFile, name: String) {
        val prefix = "$name."
        dir.listFiles().forEach { f ->
            val n = f.name ?: return@forEach
            if (n.startsWith(prefix) &&
                STAMP_SUFFIX.matches(n.substring(prefix.length))) {
                f.delete()
            }
        }
    }

    private fun writeTo(file: DocumentFile, bytes: ByteArray) {
        // "wt" = write + truncate.
        contentResolver.openOutputStream(file.uri, "wt").use { out ->
            (out ?: throw IllegalStateException("Could not write to the backup folder.")).write(bytes)
        }
    }

    /**
     * The names of the files directly in the folder [uri]. Strict: a folder
     * that is missing, no longer permitted or can't be queried is an ERROR,
     * never an empty list (DocumentFile.listFiles() hides query failures as
     * an empty or partial result), so callers can tell "empty" from "unknown"
     * and refuse whenever in doubt.
     */
    private fun listStrict(uri: String): List<String> {
        if (tree(uri) == null) throw IllegalStateException("Backup folder not found.")
        if (!hasAccess(uri)) throw IllegalStateException("No access to the backup folder.")
        val treeUri = Uri.parse(uri)
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri, DocumentsContract.getTreeDocumentId(treeUri))
        val cursor = contentResolver.query(
            children, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null)
            ?: throw IllegalStateException("Could not read the backup folder.")
        return cursor.use { c ->
            buildList { while (c.moveToNext()) c.getString(0)?.let(::add) }
        }
    }

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun tree(uri: String): DocumentFile? =
        DocumentFile.fromTreeUri(this, Uri.parse(uri))?.takeIf { it.exists() && it.isDirectory }

    private fun hasAccess(uri: String): Boolean =
        contentResolver.persistedUriPermissions.any {
            it.uri.toString() == uri && it.isWritePermission
        }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("io", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun startPicker(intent: Intent, code: Int, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "A file picker is already open.", null)
            return
        }
        pending = result
        try {
            startActivityForResult(intent, code)
        } catch (e: Exception) {
            pending = null
            result.error("picker", e.message ?: "No file picker available.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_INSTALL) {
            pending?.success(canInstall())
            pending = null
            return
        }
        if (requestCode != REQ_FOLDER && requestCode != REQ_FILE && requestCode != REQ_SAVE) return
        val result = pending ?: return
        pending = null
        val bytes = pendingBytes
        pendingBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        if (requestCode == REQ_SAVE) {
            background(result) {
                contentResolver.openOutputStream(uri, "wt").use { out ->
                    (out ?: throw IllegalStateException("Could not save the file.")).write(bytes!!)
                }
                uri.toString()
            }
            return
        }
        if (requestCode == REQ_FOLDER) {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
                result.success(uri.toString())
            } catch (e: Exception) {
                result.error("permission", e.message ?: "Could not keep access to the folder.", null)
            }
        } else {
            background(result) {
                contentResolver.openInputStream(uri).use { input ->
                    (input ?: throw IllegalStateException("Could not open the file.")).readBytes()
                }
            }
        }
    }

    companion object {
        private const val CHANNEL = "upasthiti/storage"
        private const val OCTET = "application/octet-stream"
        private val OWN_OLD =
            Regex("""^(upasthiti-backup\.json)\.(\d+)\.old$""")
        private val STAMP_SUFFIX = Regex("""^\d+\.(tmp|old)$""")
        private const val NO_RENAME =
            "This folder doesn't support safe backups. Choose another folder."
        private const val REQ_FOLDER = 4101
        private const val REQ_FILE = 4102
        private const val REQ_SAVE = 4103
        private const val REQ_INSTALL = 4104
    }
}
