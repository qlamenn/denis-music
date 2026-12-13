package app.denismusic.denis_music

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import java.lang.ref.WeakReference
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : AudioServiceActivity() {
    private var selection: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        volumeControlStream = AudioManager.STREAM_MUSIC
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        configureDocuments(flutterEngine, applicationContext.contentResolver, WeakReference(this))
    }

    private companion object {
        const val REQUEST_FOLDER = 1842
        const val THUMBNAIL_SIZE = 144
        val reader = Executors.newSingleThreadExecutor()
        val thumbnails = Executors.newFixedThreadPool(2)

        fun configureDocuments(
            flutterEngine: FlutterEngine,
            resolver: ContentResolver,
            activity: WeakReference<MainActivity>,
        ) {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.denismusic/documents")
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "selectFolder" -> activity.get()?.selectFolder(result)
                            ?: result.error("selection_failed", "Откройте плеер, чтобы выбрать папку.", null)
                        "resolveFile", "readFile", "readThumbnail" -> {
                            val tree = call.argument<String>("tree")
                            val path = call.argument<String>("path")
                            if (tree == null || path == null) {
                                result.error("bad_path", "Папка или путь не указаны.", null)
                                return@setMethodCallHandler
                            }
                            val executor = if (call.method == "readThumbnail") thumbnails else reader
                            executor.execute {
                                try {
                                    val document = resolve(resolver, Uri.parse(tree), path)
                                    when (call.method) {
                                        "resolveFile" -> result.success(document.toString())
                                        "readThumbnail" -> result.success(readThumbnail(resolver, document))
                                        else -> {
                                            val limit = call.argument<Int>("maxBytes") ?: 0
                                            require(limit in 1..32 * 1024 * 1024)
                                            result.success(read(resolver, document, limit))
                                        }
                                    }
                                } catch (error: Exception) {
                                    result.error("document_error", error.message, path)
                                }
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
        }

        private fun resolve(resolver: ContentResolver, tree: Uri, path: String): Uri {
            require(tree.scheme == "content" && DocumentsContract.isTreeUri(tree))
            val parts = path.split('/')
            require(parts.size >= 2 && parts.all { segment ->
                segment.isNotEmpty() && segment != "." && segment != ".." && '\\' !in segment
            })
            var id = DocumentsContract.getTreeDocumentId(tree)
            val columns = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            )
            for ((index, name) in parts.withIndex()) {
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
                val expectedDirectory = index != parts.lastIndex
                val child = resolver.query(children, columns, null, null, null)?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val directory = cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR
                        if (cursor.getString(1) == name && directory == expectedDirectory) {
                            return@use cursor.getString(0)
                        }
                    }
                    null
                }
                id = child ?: throw FileNotFoundException(path)
            }
            return DocumentsContract.buildDocumentUriUsingTree(tree, id)
        }

        private fun read(resolver: ContentResolver, document: Uri, limit: Int): ByteArray =
            resolver.openInputStream(document)?.use { input ->
                val result = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    require(result.size() + count <= limit) { "Файл медиатеки слишком большой." }
                    result.write(buffer, 0, count)
                }
                result.toByteArray()
            } ?: throw FileNotFoundException(document.toString())

        private fun readThumbnail(resolver: ContentResolver, document: Uri): ByteArray? {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            resolver.openInputStream(document)?.use { BitmapFactory.decodeStream(it, null, bounds) }
            val longest = maxOf(bounds.outWidth, bounds.outHeight)
            if (longest <= 0) return null
            var sample = 1
            while (longest / sample > THUMBNAIL_SIZE * 2) sample *= 2
            val options = BitmapFactory.Options().apply { inSampleSize = sample }
            val bitmap = resolver.openInputStream(document)?.use {
                BitmapFactory.decodeStream(it, null, options)
            } ?: return null
            val scale = minOf(1.0, THUMBNAIL_SIZE.toDouble() / maxOf(bitmap.width, bitmap.height))
            val small = if (scale == 1.0) bitmap else Bitmap.createScaledBitmap(
                bitmap,
                maxOf(1, (bitmap.width * scale).roundToInt()),
                maxOf(1, (bitmap.height * scale).roundToInt()),
                true,
            )
            try {
                val format = if (small.hasAlpha()) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
                return ByteArrayOutputStream().use {
                    if (small.compress(format, 84, it)) it.toByteArray() else null
                }
            } finally {
                if (small !== bitmap) small.recycle()
                bitmap.recycle()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun selectFolder(result: MethodChannel.Result) {
        if (selection != null) {
            result.error("selection_open", "Диалог выбора уже открыт.", null)
            return
        }
        selection = result
        try {
            startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),
                REQUEST_FOLDER,
            )
        } catch (error: Exception) {
            selection = null
            result.error("selection_failed", error.message, null)
        }
    }

    @Deprecated("Result reported by the Android document picker.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_FOLDER) return
        val result = selection
        selection = null
        val tree = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (tree != null) {
            try {
                contentResolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: SecurityException) {
                // Providers without a persistable grant can still be read while the task is open.
            }
        }
        result?.success(tree?.toString())
    }

    override fun onDestroy() {
        selection?.success(null)
        selection = null
        super.onDestroy()
    }
}
