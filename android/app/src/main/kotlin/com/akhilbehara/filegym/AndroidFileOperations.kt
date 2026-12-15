package com.akhilbehara.filegym

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import java.io.File

internal object AndroidFileOperations {
    fun saveToDownloads(context: Context, source: File, name: String): String {
        require(source.isFile) { "The converted file no longer exists." }
        require(name.isNotBlank() && name == File(name).name &&
            !name.contains('\\') && name != "." && name != ".." &&
            name.none { it.isISOControl() }) { "Enter a valid file name." }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val mime = MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
                ?: "application/octet-stream"
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: error("Android could not create a file in Downloads.")
            try {
                val stream = resolver.openOutputStream(uri)
                    ?: error("Android could not open the new Downloads file.")
                stream.use { out -> source.inputStream().use { it.copyTo(out) } }
                val published = resolver.update(uri, ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }, null, null)
                check(published > 0) { "Android could not publish the Downloads file." }
                return resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: name
            } catch (e: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw e
            }
        }

        @Suppress("DEPRECATION")
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        check(downloads.isDirectory || downloads.mkdirs()) { "Downloads is unavailable." }
        val base = name.substringBeforeLast('.', name)
        val ext = if (base == name) "" else name.substring(base.length)
        var target = File(downloads, name)
        var counter = 1
        while (!target.createNewFile()) {
            target = File(downloads, "$base (${counter++})$ext")
        }
        try {
            target.outputStream().use { out -> source.inputStream().use { it.copyTo(out) } }
        } catch (e: Exception) {
            target.delete()
            throw e
        }
        MediaScannerConnection.scanFile(context, arrayOf(target.path), null, null)
        return target.name
    }

    fun convertRaster(source: File, target: File, quality: Int, scale: Double) {
        val format = when (target.extension.lowercase()) {
            "png" -> Bitmap.CompressFormat.PNG
            "jpg", "jpeg" -> Bitmap.CompressFormat.JPEG
            "webp" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            else -> error("Unsupported output image format.")
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "The image could not be decoded." }
        require(bounds.outWidth.toLong() * bounds.outHeight <= 24_000_000L) {
            "This image is too large to convert. Try a smaller copy."
        }
        val original = BitmapFactory.decodeFile(source.path)
            ?: error("The image could not be decoded.")
        var scaled = original
        var opaque: Bitmap? = null
        try {
            if (scale > 0.0 && scale < 1.0) {
                scaled = Bitmap.createScaledBitmap(original,
                    (original.width * scale).toInt().coerceAtLeast(1),
                    (original.height * scale).toInt().coerceAtLeast(1), true)
            }
            if (format == Bitmap.CompressFormat.JPEG && scaled.hasAlpha()) {
                opaque = Bitmap.createBitmap(scaled.width, scaled.height, Bitmap.Config.ARGB_8888)
                Canvas(opaque).apply {
                    drawColor(Color.WHITE)
                    drawBitmap(scaled, 0f, 0f, null)
                }
            }
            target.outputStream().use {
                check((opaque ?: scaled).compress(format, quality.coerceIn(0, 100), it)) {
                    "Android could not encode the requested image format."
                }
            }
        } catch (e: Exception) {
            target.delete()
            throw e
        } finally {
            opaque?.recycle()
            if (scaled !== original) scaled.recycle()
            original.recycle()
        }
    }

    fun extractPdfText(context: Context, source: File): String {
        require(source.isFile && source.length() <= 30L * 1024 * 1024) {
            "PDF text extraction supports files up to 30 MB."
        }
        PDFBoxResourceLoader.init(context.applicationContext)
        val memory = MemoryUsageSetting.setupMixed(8L * 1024 * 1024, 96L * 1024 * 1024)
        memory.setTempDir(context.cacheDir)
        return PDDocument.load(source, memory).use { document ->
            require(document.currentAccessPermission.canExtractContent()) {
                "This PDF does not allow text extraction."
            }
            require(document.numberOfPages <= 300) { "Split this PDF into sections of at most 300 pages." }
            val text = PDFTextStripper().apply { sortByPosition = true }.getText(document).trim()
            require(text.isNotEmpty()) {
                "No selectable text was found. Image-only PDFs need OCR before text export."
            }
            text
        }
    }
}
