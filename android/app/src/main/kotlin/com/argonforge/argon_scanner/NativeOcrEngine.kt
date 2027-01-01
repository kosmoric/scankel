package com.argonforge.argon_scanner

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.googlecode.tesseract.android.TessBaseAPI
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Private on-device Android Tesseract 5 OCR bridge (`cz.adaptech.tesseract4android`, Apache-2.0).
 *
 * Uses LSTM-only (`OEM_LSTM_ONLY`) with user-downloaded `tessdata_fast` models stored
 * persistently outside cache (supporting English `eng`, Arabic `ara`, and Kurdish Sorani
 * Arabic script `Arabic`).
 */
class NativeOcrEngine : MethodChannel.MethodCallHandler {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "recognizeFile" -> handleRecognizeFile(call, result)
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        executor.shutdown()
    }

    private fun handleRecognizeFile(call: MethodCall, result: MethodChannel.Result) {
        val imagePath = call.argument<String>("imagePath")
        val dataPath = call.argument<String>("dataPath")
        val language = call.argument<String>("language") ?: "eng"

        if (imagePath.isNullOrBlank() || dataPath.isNullOrBlank()) {
            result.error("ARG_ERROR", "Missing imagePath or dataPath", null)
            return
        }

        executor.execute {
            var tess: TessBaseAPI? = null
            var bitmap: Bitmap? = null
            try {
                val imgFile = File(imagePath)
                if (!imgFile.exists()) {
                    throw IllegalArgumentException("Image file does not exist: $imagePath")
                }

                // Verify every requested traineddata exists before initializing native engine.
                val tessDir = File(dataPath, "tessdata")
                val langs = language.split("+").map { it.trim() }.filter { it.isNotEmpty() }
                for (code in langs) {
                    val modelFile = File(tessDir, "$code.traineddata")
                    if (!modelFile.exists() || modelFile.length() < 1024L) {
                        throw IllegalStateException("Missing OCR language pack: $code.traineddata")
                    }
                }

                bitmap = decodeForOcr(imagePath, maxDim = 2400)
                    ?: throw IllegalArgumentException("Failed to decode image for OCR.")

                tess = TessBaseAPI()
                val ok = tess.init(dataPath, language, TessBaseAPI.OEM_LSTM_ONLY)
                if (!ok) {
                    throw IllegalStateException("Tesseract failed to initialize for '$language'.")
                }
                tess.setPageSegMode(TessBaseAPI.PageSegMode.PSM_AUTO)
                tess.setImage(bitmap)
                val text = (tess.utF8Text ?: "").trim()
                mainHandler.post { result.success(text) }
            } catch (t: Throwable) {
                Log.e("NativeOcrEngine", "Tesseract OCR failed: ${t.message}", t)
                mainHandler.post { result.error("OCR_ERR", t.message ?: t.toString(), null) }
            } finally {
                try {
                    tess?.recycle()
                } catch (_: Throwable) {}
                try {
                    bitmap?.recycle()
                } catch (_: Throwable) {}
            }
        }
    }

    private fun decodeForOcr(path: String, maxDim: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val rawW = bounds.outWidth
        val rawH = bounds.outHeight
        if (rawW <= 0 || rawH <= 0) return null

        var sample = 1
        val maxRaw = max(rawW, rawH)
        while (maxRaw / (sample * 2) >= maxDim) {
            sample *= 2
        }

        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeFile(path, opts) ?: return null

        val exifMatrix = readExifTransformMatrix(path)
        val oriented = if (exifMatrix != null) {
            Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, exifMatrix, true).also {
                if (it !== decoded) decoded.recycle()
            }
        } else {
            decoded
        }

        val longest = max(oriented.width, oriented.height)
        if (longest <= maxDim) return oriented
        val scale = maxDim.toFloat() / longest.toFloat()
        val nw = max(1, (oriented.width * scale).roundToInt())
        val nh = max(1, (oriented.height * scale).roundToInt())
        return Bitmap.createScaledBitmap(oriented, nw, nh, true).also {
            if (it !== oriented) oriented.recycle()
        }
    }

    private fun readExifTransformMatrix(path: String): Matrix? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return null
        return try {
            val exif = ExifInterface(path)
            val m = Matrix()
            when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.postScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.postScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> {
                    m.postRotate(90f)
                    m.postScale(-1f, 1f)
                }
                ExifInterface.ORIENTATION_TRANSVERSE -> {
                    m.postRotate(270f)
                    m.postScale(-1f, 1f)
                }
                else -> return null
            }
            m
        } catch (_: Throwable) {
            null
        }
    }
}
