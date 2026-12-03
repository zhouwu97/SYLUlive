package app.guga.schedule

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import java.io.File

/**
 * 课表存档文件：下载/咕嘎课程表/名称.guga.json，一份存档一个文件。
 *
 * Android 10+ 用 MediaStore 写入，不要权限；但 MediaStore 只列得出本次安装写入的文件。
 * 重装后或从别处拷来的存档，要用户在系统选择器里给这个文件夹授权一次（持久化的目录授权）。
 * Android 9 及以下直接读写公共下载目录，需要存储权限，由 MainActivity 先申请。
 */
object Archives {
    const val FOLDER = "咕嘎课程表"
    const val SUFFIX = ".guga.json"
    private const val PREFS = "guga_archives"
    private const val TREE = "tree"
    private val relative = "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER/"

    /** 系统选择器打开时先定位到这个文件夹。 */
    val initialFolder: Uri = DocumentsContract.buildDocumentUri(
        "com.android.externalstorage.documents", "primary:${Environment.DIRECTORY_DOWNLOADS}/$FOLDER")

    val legacy get() = Build.VERSION.SDK_INT < 29

    private fun legacyDir() =
        File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), FOLDER)

    fun write(context: Context, name: String, text: String): String {
        val file = "$name$SUFFIX"
        if (legacy) {
            val dir = legacyDir().apply { mkdirs() }
            var target = File(dir, file)
            var n = 1
            while (target.exists()) target = File(dir, "$name (${n++})$SUFFIX")
            target.writeText(text)
            return Uri.fromFile(target).toString()
        }
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, file)
            put(MediaStore.Downloads.MIME_TYPE, "application/json")
            put(MediaStore.Downloads.RELATIVE_PATH, relative)
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("insert")
        resolver.openOutputStream(uri, "w")!!.use { it.write(text.toByteArray()) }
        return uri.toString()
    }

    /**
     * 按修改时间倒序；同名文件只留一份（自己写的和授权目录里看到的是同一个文件）。
     * 收所有 .json：系统遇到重名会改成「名称.guga (1).json」。
     */
    fun list(context: Context): List<Map<String, Any>> {
        val found = linkedMapOf<String, Map<String, Any>>()
        fun add(uri: Uri, name: String, modified: Long) {
            if (name.endsWith(".json") && name !in found) {
                found[name] = mapOf("uri" to uri.toString(), "name" to name, "modified" to modified)
            }
        }
        if (legacy) {
            legacyDir().listFiles()?.forEach { add(Uri.fromFile(it), it.name, it.lastModified()) }
        } else {
            context.contentResolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                arrayOf(MediaStore.Downloads._ID, MediaStore.Downloads.DISPLAY_NAME, MediaStore.Downloads.DATE_MODIFIED),
                "${MediaStore.Downloads.RELATIVE_PATH}=?", arrayOf(relative), null,
            )?.use { c ->
                while (c.moveToNext()) {
                    add(
                        android.content.ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, c.getLong(0)),
                        c.getString(1), c.getLong(2) * 1000,
                    )
                }
            }
            tree(context)?.let { tree ->
                try {
                    val children = DocumentsContract.buildChildDocumentsUriUsingTree(
                        tree, DocumentsContract.getTreeDocumentId(tree))
                    context.contentResolver.query(
                        children,
                        arrayOf(
                            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                        ),
                        null, null, null,
                    )?.use { c ->
                        while (c.moveToNext()) {
                            add(DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0)), c.getString(1), c.getLong(2))
                        }
                    }
                } catch (e: SecurityException) {
                    // 授权被撤销或文件夹已删除：忘掉它，页面重新显示授权入口。
                    prefs(context).edit().remove(TREE).apply()
                }
            }
        }
        return found.values.sortedByDescending { it["modified"] as Long }
    }

    fun read(context: Context, uri: String): String =
        context.contentResolver.openInputStream(Uri.parse(uri))!!.use { it.readBytes().decodeToString() }

    fun delete(context: Context, uri: String) {
        val target = Uri.parse(uri)
        when {
            target.scheme == "file" -> File(target.path!!).delete()
            DocumentsContract.isDocumentUri(context, target) ->
                DocumentsContract.deleteDocument(context.contentResolver, target)
            else -> context.contentResolver.delete(target, null, null)
        }
    }

    /** 旧系统要存储权限；新系统看有没有文件夹授权（没有也能写和列出自己写的）。 */
    fun granted(context: Context) = if (legacy)
        context.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
    else tree(context) != null

    fun keep(context: Context, tree: Uri) {
        context.contentResolver.takePersistableUriPermission(
            tree, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or
                android.content.Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        prefs(context).edit().putString(TREE, tree.toString()).apply()
    }

    private fun tree(context: Context): Uri? {
        val saved = prefs(context).getString(TREE, null) ?: return null
        val uri = Uri.parse(saved)
        return uri.takeIf { context.contentResolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission } }
    }

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
