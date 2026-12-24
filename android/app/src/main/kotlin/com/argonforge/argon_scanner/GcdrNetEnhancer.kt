package com.argonforge.argon_scanner

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import java.io.File
import java.nio.FloatBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/**
 * Native Android ONNX Runtime engine powered by **GC-Net** from **GCDRNet** (MIT License):
 * - Jiaxin Zhang et al., "Appearance Enhancement for Camera-captured Document
 *   Images in the Wild", IEEE Transactions on Artificial Intelligence, 2023.
 *
 * Removes DR-Net (which was 15.3 MB, 3x slower, and introduced blue/black smudges
 * on sharp diagonal sunlight shadows) and instead uses GC-Net's clean 3-channel
 * illumination map upsampled to **full camera resolution** + a text-preserving
 * contrast curve verified on both regular and hard-shadow Kurdish pages.
 */
class GcdrNetEnhancer(private val context: Context) {
    companion object {
        private const val TAG = "GcdrNetEnhancer"
        private const val GCNET_ASSET = "gcnet.onnx"
        private const val MAX_MODEL_DIM = 512
    }

    private var env: OrtEnvironment? = null
    private var gcSession: OrtSession? = null
    private var gcInputName: String = "input"
    private var initAttempted = false

    // Precomputed 512-entry LUT for Curve B (verified visually on both real pages).
    private val curveLut: FloatArray = FloatArray(512) { i ->
        val lum = (i / 511f) * 1.1f
        val blackPt = 0.18f
        val whitePt = 0.94f
        val gamma = 1.65f
        val t = ((lum - blackPt) / (whitePt - blackPt)).coerceIn(0f, 1f)
        val tf = t.toDouble().pow(gamma.toDouble()).toFloat()
        val pb = ((lum - 0.90f) / (whitePt - 0.90f)).coerceIn(0f, 1f)
        (tf * (1f - pb * 0.75f) + pb * 0.75f).coerceIn(0f, 1f)
    }

    @Synchronized
    fun ensureInitialized(): Boolean {
        if (gcSession != null) return true
        if (initAttempted) return false
        initAttempted = true
        return try {
            val t0 = System.currentTimeMillis()
            val ortEnv = OrtEnvironment.getEnvironment()
            val gcFile = ensureAssetFile(GCNET_ASSET)
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(4)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val gc = ortEnv.createSession(gcFile.absolutePath, opts)
            gcInputName = gc.inputNames.first()
            env = ortEnv
            gcSession = gc
            Log.i(TAG, "Loaded GC-Net OK in ${System.currentTimeMillis() - t0} ms")
            true
        } catch (t: Throwable) {
            Log.e(TAG, "Failed to initialize GC-Net: ${t.message}", t)
            false
        }
    }

    private fun ensureAssetFile(assetName: String): File {
        val outFile = File(context.noBackupFilesDir, assetName)
        if (outFile.exists() && outFile.length() > 1024L) return outFile
        context.assets.open(assetName).use { input ->
            outFile.outputStream().use { output ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
        }
        return outFile
    }

    /**
     * Removes shadows using GC-Net at full camera resolution.
     * - `applyEnhanceCurve == true` -> **Enhance**: spotless white paper, deep black ink, crisp colors.
     * - `applyEnhanceCurve == false` -> **No Shadow**: natural soft shadow-free photo.
     */
    @Synchronized
    fun enhance(src: Bitmap, applyEnhanceCurve: Boolean = true): Bitmap? {
        if (!ensureInitialized()) return null
        val ortEnv = env ?: return null
        val gc = gcSession ?: return null

        return try {
            val t0 = System.currentTimeMillis()
            val origW = src.width
            val origH = src.height

            val maxSide = max(origW, origH).toFloat()
            val scale = (MAX_MODEL_DIM.toFloat() / maxSide).coerceAtMost(1f)
            val rawW = max(64, (origW * scale).roundToInt())
            val rawH = max(64, (origH * scale).roundToInt())
            val mW = max(64, ((rawW + 31) / 32) * 32)
            val mH = max(64, ((rawH + 31) / 32) * 32)
            val padW = mW - rawW
            val padH = mH - rawH

            val small = if (origW == rawW && origH == rawH) {
                src
            } else {
                Bitmap.createScaledBitmap(src, rawW, rawH, true)
            }
            val smallPx = IntArray(rawW * rawH)
            small.getPixels(smallPx, 0, rawW, 0, 0, rawW, rawH)
            if (small !== src) small.recycle()

            // Pack NCHW [1, 3, mH, mW] in BGR order with reflect padding.
            val plane = mW * mH
            val gcBuf = FloatBuffer.allocate(3 * plane)
            val gcArr = gcBuf.array()
            for (y in 0 until mH) {
                val sy = if (y < padH) min(rawH - 1, padH - y) else (y - padH)
                val srcRow = sy * rawW
                val dstRow = y * mW
                for (x in 0 until mW) {
                    val sx = if (x < padW) min(rawW - 1, padW - x) else (x - padW)
                    val c = smallPx[srcRow + sx]
                    val idx = dstRow + x
                    gcArr[idx] = (c and 0xFF) / 255f
                    gcArr[plane + idx] = ((c shr 8) and 0xFF) / 255f
                    gcArr[2 * plane + idx] = ((c shr 16) and 0xFF) / 255f
                }
            }

            val gcTensor = OnnxTensor.createTensor(ortEnv, gcBuf, longArrayOf(1, 3, mH.toLong(), mW.toLong()))
            val shadowArr: FloatArray
            try {
                gc.run(mapOf(gcInputName to gcTensor)).use { gcOut ->
                    val outTensor = gcOut[0] as OnnxTensor
                    val outBuf = outTensor.floatBuffer
                    shadowArr = FloatArray(outBuf.remaining())
                    outBuf.get(shadowArr)
                }
            } finally {
                gcTensor.close()
            }

            // Build unpadded low-res shadow map Bitmap and upsample smoothly to FULL camera res.
            val shSmallPx = IntArray(rawW * rawH)
            for (y in 0 until rawH) {
                val sRow = (y + padH) * mW + padW
                val dRow = y * rawW
                for (x in 0 until rawW) {
                    val si = sRow + x
                    val bb = (shadowArr[si].coerceIn(0.04f, 1f) * 255f).roundToInt()
                    val gg = (shadowArr[plane + si].coerceIn(0.04f, 1f) * 255f).roundToInt()
                    val rr = (shadowArr[2 * plane + si].coerceIn(0.04f, 1f) * 255f).roundToInt()
                    shSmallPx[dRow + x] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
                }
            }
            val shSmallBmp = Bitmap.createBitmap(shSmallPx, rawW, rawH, Bitmap.Config.ARGB_8888)
            val shFullBmp = if (rawW == origW && rawH == origH) {
                shSmallBmp
            } else {
                Bitmap.createScaledBitmap(shSmallBmp, origW, origH, true).also {
                    shSmallBmp.recycle()
                }
            }

            val n = origW * origH
            val origPx = IntArray(n)
            val shPx = IntArray(n)
            src.getPixels(origPx, 0, origW, 0, 0, origW, origH)
            shFullBmp.getPixels(shPx, 0, origW, 0, 0, origW, origH)
            shFullBmp.recycle()

            val outPx = IntArray(n)
            for (i in 0 until n) {
                val oc = origPx[i]
                val sc = shPx[i]
                val oR = ((oc shr 16) and 0xFF) / 255f
                val oG = ((oc shr 8) and 0xFF) / 255f
                val oB = (oc and 0xFF) / 255f
                val sR = max(0.04f, ((sc shr 16) and 0xFF) / 255f)
                val sG = max(0.04f, ((sc shr 8) and 0xFF) / 255f)
                val sB = max(0.04f, (sc and 0xFF) / 255f)

                val nr = (oR / sR).coerceIn(0f, 1.1f)
                val ng = (oG / sG).coerceIn(0f, 1.1f)
                val nb = (oB / sB).coerceIn(0f, 1.1f)

                if (!applyEnhanceCurve) {
                    val rr = (nr * 255f).roundToInt().coerceIn(0, 255)
                    val gg = (ng * 255f).roundToInt().coerceIn(0, 255)
                    val bb = (nb * 255f).roundToInt().coerceIn(0, 255)
                    outPx[i] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
                } else {
                    val lum = 0.299f * nr + 0.587f * ng + 0.114f * nb
                    val li = ((lum / 1.1f) * 511f).toInt().coerceIn(0, 511)
                    val scaleL = if (lum > 0.005f) curveLut[li] / lum else 1f
                    var r = nr * scaleL * 255f
                    var g = ng * scaleL * 255f
                    var b = nb * scaleL * 255f

                    val maxC = max(r, max(g, b))
                    val minC = min(r, min(g, b))
                    val sat = if ((maxC - minC) > 12f) 1.18f else 1f
                    val m = 0.299f * r + 0.587f * g + 0.114f * b
                    val rr = (m + (r - m) * sat).roundToInt().coerceIn(0, 255)
                    val gg = (m + (g - m) * sat).roundToInt().coerceIn(0, 255)
                    val bb = (m + (b - m) * sat).roundToInt().coerceIn(0, 255)
                    outPx[i] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
                }
            }

            val finalPx = if (applyEnhanceCurve) unsharpMask(outPx, origW, origH, 0.55f) else outPx
            val result = Bitmap.createBitmap(finalPx, origW, origH, Bitmap.Config.ARGB_8888)
            Log.i(TAG, "gcnet ${origW}x${origH} (curve=$applyEnhanceCurve net=${mW}x${mH}) done in ${System.currentTimeMillis() - t0} ms")
            result
        } catch (t: Throwable) {
            Log.e(TAG, "GC-Net enhance failed: ${t.message}", t)
            null
        }
    }

    private fun unsharpMask(pixels: IntArray, w: Int, h: Int, amount: Float): IntArray {
        val out = IntArray(w * h)
        for (y in 0 until h) {
            val yc = y * w
            val ym = max(0, y - 1) * w
            val yp = min(h - 1, y + 1) * w
            for (x in 0 until w) {
                val xm = max(0, x - 1)
                val xp = min(w - 1, x + 1)
                val ci = yc + x
                val c = pixels[ci]
                val t = pixels[ym + x]
                val b = pixels[yp + x]
                val l = pixels[yc + xm]
                val r = pixels[yc + xp]
                val cR = (c shr 16) and 0xFF
                val cG = (c shr 8) and 0xFF
                val cB = c and 0xFF
                val bR = (cR * 4 + ((t shr 16) and 0xFF) + ((b shr 16) and 0xFF) + ((l shr 16) and 0xFF) + ((r shr 16) and 0xFF)) * 0.125f
                val bG = (cG * 4 + ((t shr 8) and 0xFF) + ((b shr 8) and 0xFF) + ((l shr 8) and 0xFF) + ((r shr 8) and 0xFF)) * 0.125f
                val bB = (cB * 4 + (t and 0xFF) + (b and 0xFF) + (l and 0xFF) + (r and 0xFF)) * 0.125f
                val oR = (cR + (cR - bR) * amount).roundToInt().coerceIn(0, 255)
                val oG = (cG + (cG - bG) * amount).roundToInt().coerceIn(0, 255)
                val oB = (cB + (cB - bB) * amount).roundToInt().coerceIn(0, 255)
                out[ci] = (0xFF shl 24) or (oR shl 16) or (oG shl 8) or oB
            }
        }
        return out
    }

    @Synchronized
    fun close() {
        try {
            gcSession?.close()
        } catch (_: Throwable) {}
        gcSession = null
        initAttempted = false
    }
}
