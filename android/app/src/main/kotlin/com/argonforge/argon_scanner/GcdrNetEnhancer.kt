package com.argonforge.argon_scanner

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import java.io.File
import java.nio.FloatBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/**
 * Native Android ONNX Runtime engine powered by **GC-Net** from **GCDRNet** (MIT License):
 * - Jiaxin Zhang et al., "Appearance Enhancement for Camera-captured Document
 *   Images in the Wild", IEEE Transactions on Artificial Intelligence, 2023.
 *
 * Pipeline for **Enhance (Magic Color)**:
 * 1. GC-Net 3-channel illumination flattening (`orig / S`) upsampled to full camera res.
 * 2. Adaptive local white-point calibration (~120px 85th-percentile reference + global 82nd-pct).
 * 3. Chroma-aware dual-curve tone mapping:
 *    - Neutral text/paper: pure `#FFFFFF` snap (>= 0.83), jet-black crisp ink curve (`t^1.85` + S-curve),
 *      neutral near-white desaturation (zero yellow/blue cast).
 *    - Colored banners/stamps: gentle `gamma=1.15` curve + `1.22` saturation boost.
 * 4. Thresholded separable 5-tap Gaussian unsharp mask (`[1,4,6,4,1]/16`, `amount=0.85`, `thresh=5`).
 */
class GcdrNetEnhancer(private val context: Context) {
    companion object {
        private const val TAG = "GcdrNetEnhancer"
        private const val GCNET_ASSET = "gcnet.onnx"
        private const val MAX_MODEL_DIM = 512

        // Precomputed 512-entry LUTs for gentle, anti-alias-preserving dual-curve tone mapping:
        // - Neutral text & paper: blackPt=0.14, whiteSnap=0.89, gamma=1.38 (unbroken strokes + spotless #FFFFFF)
        // - Colored graphics/headers: blackPt=0.06, whitePt=0.98, gamma=1.08 (natural colors + crisp white header text)
        private val neutralInkLut = FloatArray(512) { i ->
            val lum = (i / 511f) * 1.2f
            if (lum >= 0.89f) {
                1f
            } else {
                val t = ((lum - 0.14f) / (0.89f - 0.14f)).coerceIn(0f, 1f)
                t.toDouble().pow(1.38).toFloat().coerceIn(0f, 1f)
            }
        }

        private val colorCurveLut = FloatArray(512) { i ->
            val lum = (i / 511f) * 1.2f
            val t = ((lum - 0.06f) / (0.98f - 0.06f)).coerceIn(0f, 1f)
            t.toDouble().pow(1.08).toFloat().coerceIn(0f, 1f)
        }

        /**
         * Shared adaptive white-point + chroma-aware dual-curve + 5-tap thresholded unsharp
         * enhancer used by BOTH GC-Net and the fast morphological fallback (so thumbnails
         * and full previews always match 1:1).
         *
         * Input `normR/normG/normB` hold illumination-flattened floats in roughly `[0..1.2]`.
         */
        fun applyChromaAwareEnhance(
            normR: FloatArray,
            normG: FloatArray,
            normB: FloatArray,
            w: Int,
            h: Int,
        ): IntArray {
            val n = w * h
            // 1. Smooth, halo-free local white-paper calibration (~80px long edge, 3 blur passes).
            val maxSide = max(w, h).toFloat()
            val scale = (80f / maxSide).coerceAtMost(1f)
            val gw = max(10, (w * scale).roundToInt())
            val gh = max(10, (h * scale).roundToInt())
            val nG = gw * gh
            val cellW = w.toFloat() / gw
            val cellH = h.toFloat() / gh
            val grid = FloatArray(nG)
            val cellSamples = FloatArray(25)

            for (gy in 0 until gh) {
                val y0 = (gy * cellH).toInt().coerceIn(0, h - 1)
                val y1 = min(h, max(y0 + 1, ((gy + 1) * cellH).toInt()))
                val sy = max(1, (y1 - y0) / 5)
                for (gx in 0 until gw) {
                    val x0 = (gx * cellW).toInt().coerceIn(0, w - 1)
                    val x1 = min(w, max(x0 + 1, ((gx + 1) * cellW).toInt()))
                    val sx = max(1, (x1 - x0) / 5)
                    var cnt = 0
                    var y = y0
                    while (y < y1 && cnt < 25) {
                        val row = y * w
                        var x = x0
                        while (x < x1 && cnt < 25) {
                            val idx = row + x
                            val l = 0.299f * normR[idx] + 0.587f * normG[idx] + 0.114f * normB[idx]
                            cellSamples[cnt++] = l
                            x += sx
                        }
                        y += sy
                    }
                    if (cnt > 0) {
                        java.util.Arrays.sort(cellSamples, 0, cnt)
                        val p85 = ((cnt - 1) * 0.85f).roundToInt().coerceIn(0, cnt - 1)
                        grid[gy * gw + gx] = cellSamples[p85].coerceIn(0.35f, 1.15f)
                    } else {
                        grid[gy * gw + gx] = 1f
                    }
                }
            }

            val sortedRaw = grid.copyOf()
            sortedRaw.sort()
            val paperRef = max(0.60f, sortedRaw[(nG * 0.82f).toInt().coerceIn(0, nG - 1)])

            // Clamp non-paper cells (dark photos / colored headers) toward paperRef BEFORE blurring
            // so brown/gold headers are never mistaken for shadowed white paper!
            for (i in 0 until nG) {
                if (grid[i] < paperRef * 0.76f) {
                    grid[i] = paperRef * 0.88f + grid[i] * 0.12f
                }
            }

            val tmp = FloatArray(nG)
            repeat(3) {
                for (y in 0 until gh) {
                    val row = y * gw
                    for (x in 0 until gw) {
                        var sum = 0f
                        var c = 0
                        for (k in -2..2) {
                            sum += grid[row + (x + k).coerceIn(0, gw - 1)]
                            c++
                        }
                        tmp[row + x] = sum / c
                    }
                }
                for (y in 0 until gh) {
                    for (x in 0 until gw) {
                        var sum = 0f
                        var c = 0
                        for (k in -2..2) {
                            sum += tmp[(y + k).coerceIn(0, gh - 1) * gw + x]
                            c++
                        }
                        grid[y * gw + x] = sum / c
                    }
                }
            }

            val invW = if (w > 1) 1f / (w - 1) else 0f
            val invH = if (h > 1) 1f / (h - 1) else 0f
            val out = IntArray(n)

            var idx = 0
            for (y in 0 until h) {
                val fy = (y * invH * (gh - 1)).coerceIn(0f, (gh - 1).toFloat())
                val y0 = fy.toInt()
                val y1 = min(gh - 1, y0 + 1)
                val ty = fy - y0
                val row0 = y0 * gw
                val row1 = y1 * gw
                for (x in 0 until w) {
                    val fx = (x * invW * (gw - 1)).coerceIn(0f, (gw - 1).toFloat())
                    val x0 = fx.toInt()
                    val x1 = min(gw - 1, x0 + 1)
                    val tx = fx - x0
                    val top = grid[row0 + x0] + (grid[row0 + x1] - grid[row0 + x0]) * tx
                    val bot = grid[row1 + x0] + (grid[row1 + x1] - grid[row1 + x0]) * tx
                    val localWhite = top + (bot - top) * ty
                    val effWhite = max(paperRef * 0.78f, paperRef * 0.25f + localWhite * 0.75f)

                    val r0 = normR[idx]
                    val g0 = normG[idx]
                    val b0 = normB[idx]
                    val rawMax = max(r0, max(g0, b0))
                    val rawMin = min(r0, min(g0, b0))
                    val rawChroma = rawMax - rawMin
                    val cw = ((rawChroma - 0.07f) / 0.11f).coerceIn(0f, 1f)

                    // Colored regions normalize more gently toward paperRef so warm gold/brown
                    // banners keep their true hue and luminance without neon blowout.
                    val whiteDiv = effWhite * (1f - cw * 0.45f) + max(0.88f, paperRef) * (cw * 0.45f)
                    val nr = (r0 / whiteDiv).coerceIn(0f, 1.2f)
                    val ng = (g0 / whiteDiv).coerceIn(0f, 1.2f)
                    val nb = (b0 / whiteDiv).coerceIn(0f, 1.2f)

                    val lum = 0.299f * nr + 0.587f * ng + 0.114f * nb
                    val maxC = max(nr, max(ng, nb))
                    val minC = min(nr, min(ng, nb))
                    val chroma = maxC - minC

                    val li = ((lum / 1.2f) * 511f).toInt().coerceIn(0, 511)

                    // Neutral text & paper path (smooth anti-aliased strokes + spotless white paper).
                    val nTargetLum = neutralInkLut[li]
                    val nScale = if (lum > 0.005f) nTargetLum / lum else 1f
                    var nR = (nr * nScale).coerceIn(0f, 1f)
                    var nG = (ng * nScale).coerceIn(0f, 1f)
                    var nB = (nb * nScale).coerceIn(0f, 1f)
                    if (lum > 0.84f && chroma < 0.08f) {
                        val desat = (((lum - 0.84f) / 0.06f).coerceIn(0f, 1f) *
                            ((0.08f - chroma) / 0.08f).coerceIn(0f, 1f)).coerceIn(0f, 1f)
                        nR = nR * (1f - desat) + nTargetLum * desat
                        nG = nG * (1f - desat) + nTargetLum * desat
                        nB = nB * (1f - desat) + nTargetLum * desat
                    }

                    // Colored graphics / headers / stamps path.
                    var rOut = nR
                    var gOut = nG
                    var bOut = nB
                    if (cw > 0.001f) {
                        val cTargetLum = colorCurveLut[li]
                        val cScale = if (lum > 0.005f) cTargetLum / lum else 1f
                        val crRaw = (nr * cScale).coerceIn(0f, 1f)
                        val cgRaw = (ng * cScale).coerceIn(0f, 1f)
                        val cbRaw = (nb * cScale).coerceIn(0f, 1f)
                        val cm = 0.299f * crRaw + 0.587f * cgRaw + 0.114f * cbRaw
                        val cR = (cm + (crRaw - cm) * 1.08f).coerceIn(0f, 1f)
                        val cG = (cm + (cgRaw - cm) * 1.08f).coerceIn(0f, 1f)
                        val cB = (cm + (cbRaw - cm) * 1.08f).coerceIn(0f, 1f)
                        rOut = nR * (1f - cw) + cR * cw
                        gOut = nG * (1f - cw) + cG * cw
                        bOut = nB * (1f - cw) + cB * cw
                    }

                    val rr = (rOut * 255f).roundToInt().coerceIn(0, 255)
                    val gg = (gOut * 255f).roundToInt().coerceIn(0, 255)
                    val bb = (bOut * 255f).roundToInt().coerceIn(0, 255)
                    out[idx++] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
                }
            }

            // Subtle separable 5-tap Gaussian ([1, 4, 6, 4, 1] / 16) noise-thresholded unsharp mask.
            return unsharpMask5x5(out, w, h, amount = 0.42f, threshold = 6)
        }

        /**
         * Memory-efficient 5-tap separable Gaussian unsharp mask (`[1, 4, 6, 4, 1] / 16`)
         * using a 5-row rolling ring buffer (`5 * w * 3` floats instead of `3 * w * h` floats,
         * saving ~50 MB of peak JVM heap on 2400×1800 pages).
         */
        fun unsharpMask5x5(
            pixels: IntArray,
            w: Int,
            h: Int,
            amount: Float,
            threshold: Int,
        ): IntArray {
            val out = IntArray(w * h)
            val ringR = Array(5) { FloatArray(w) }
            val ringG = Array(5) { FloatArray(w) }
            val ringB = Array(5) { FloatArray(w) }
            val ringRowIdx = IntArray(5) { Int.MIN_VALUE }

            fun computeHorizRow(srcY: Int): Int {
                val cy = srcY.coerceIn(0, h - 1)
                val slot = cy % 5
                if (ringRowIdx[slot] == cy) return slot
                val row = cy * w
                val rBuf = ringR[slot]
                val gBuf = ringG[slot]
                val bBuf = ringB[slot]
                for (x in 0 until w) {
                    val p0 = pixels[row + max(0, x - 2)]
                    val p1 = pixels[row + max(0, x - 1)]
                    val p2 = pixels[row + x]
                    val p3 = pixels[row + min(w - 1, x + 1)]
                    val p4 = pixels[row + min(w - 1, x + 2)]
                    rBuf[x] = (((p0 shr 16) and 0xFF) + ((p1 shr 16) and 0xFF) * 4 + ((p2 shr 16) and 0xFF) * 6 + ((p3 shr 16) and 0xFF) * 4 + ((p4 shr 16) and 0xFF)) * 0.0625f
                    gBuf[x] = (((p0 shr 8) and 0xFF) + ((p1 shr 8) and 0xFF) * 4 + ((p2 shr 8) and 0xFF) * 6 + ((p3 shr 8) and 0xFF) * 4 + ((p4 shr 8) and 0xFF)) * 0.0625f
                    bBuf[x] = ((p0 and 0xFF) + (p1 and 0xFF) * 4 + (p2 and 0xFF) * 6 + (p3 and 0xFF) * 4 + (p4 and 0xFF)) * 0.0625f
                }
                ringRowIdx[slot] = cy
                return slot
            }

            for (y in 0 until h) {
                val s0 = computeHorizRow(y - 2)
                val s1 = computeHorizRow(y - 1)
                val s2 = computeHorizRow(y)
                val s3 = computeHorizRow(y + 1)
                val s4 = computeHorizRow(y + 2)
                val r0 = ringR[s0]; val r1 = ringR[s1]; val r2 = ringR[s2]; val r3 = ringR[s3]; val r4 = ringR[s4]
                val g0 = ringG[s0]; val g1 = ringG[s1]; val g2 = ringG[s2]; val g3 = ringG[s3]; val g4 = ringG[s4]
                val b0 = ringB[s0]; val b1 = ringB[s1]; val b2 = ringB[s2]; val b3 = ringB[s3]; val b4 = ringB[s4]
                val rowBase = y * w
                for (x in 0 until w) {
                    val ci = rowBase + x
                    val c = pixels[ci]
                    val cR = (c shr 16) and 0xFF
                    val cG = (c shr 8) and 0xFF
                    val cB = c and 0xFF

                    val bR = (r0[x] + r1[x] * 4f + r2[x] * 6f + r3[x] * 4f + r4[x]) * 0.0625f
                    val bG = (g0[x] + g1[x] * 4f + g2[x] * 6f + g3[x] * 4f + g4[x]) * 0.0625f
                    val bB = (b0[x] + b1[x] * 4f + b2[x] * 6f + b3[x] * 4f + b4[x]) * 0.0625f

                    val dR = cR - bR
                    val dG = cG - bG
                    val dB = cB - bB
                    val oR = if (abs(dR) < threshold) cR else (cR + dR * amount).roundToInt().coerceIn(0, 255)
                    val oG = if (abs(dG) < threshold) cG else (cG + dG * amount).roundToInt().coerceIn(0, 255)
                    val oB = if (abs(dB) < threshold) cB else (cB + dB * amount).roundToInt().coerceIn(0, 255)
                    out[ci] = (0xFF shl 24) or (oR shl 16) or (oG shl 8) or oB
                }
            }
            return out
        }
    }

    private var env: OrtEnvironment? = null
    private var gcSession: OrtSession? = null
    private var gcInputName: String = "input"
    private var initAttempted = false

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
        val expectedSize = try {
            context.assets.openFd(assetName).use { it.declaredLength }
        } catch (_: Throwable) {
            -1L
        }
        val cacheName = if (expectedSize > 0L) "gcnet_${expectedSize}.onnx" else assetName
        val outFile = File(context.noBackupFilesDir, cacheName)
        if (outFile.exists() && (expectedSize <= 0L || outFile.length() == expectedSize)) {
            return outFile
        }
        // Clean up any older cached gcnet*.onnx versions.
        context.noBackupFilesDir.listFiles()?.forEach { f ->
            if (f.name.startsWith("gcnet") && f.name.endsWith(".onnx") && f.name != cacheName) {
                try {
                    f.delete()
                } catch (_: Throwable) {}
            }
        }
        val tmpFile = File(context.noBackupFilesDir, "$cacheName.tmp")
        context.assets.open(assetName).use { input ->
            tmpFile.outputStream().use { output ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
        }
        if (outFile.exists()) outFile.delete()
        tmpFile.renameTo(outFile)
        return outFile
    }

    /**
     * Removes shadows using GC-Net at full camera resolution.
     * - `applyEnhanceCurve == true` -> **Enhance**: spotless `#FFFFFF` paper, jet-black ink, crisp colors.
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
            val normR = FloatArray(n)
            val normG = FloatArray(n)
            val normB = FloatArray(n)
            run {
                val origPx = IntArray(n)
                val shPx = IntArray(n)
                src.getPixels(origPx, 0, origW, 0, 0, origW, origH)
                shFullBmp.getPixels(shPx, 0, origW, 0, 0, origW, origH)
                shFullBmp.recycle()

                for (i in 0 until n) {
                    val oc = origPx[i]
                    val sc = shPx[i]
                    val oR = ((oc shr 16) and 0xFF) / 255f
                    val oG = ((oc shr 8) and 0xFF) / 255f
                    val oB = (oc and 0xFF) / 255f
                    val sR = max(0.04f, ((sc shr 16) and 0xFF) / 255f)
                    val sG = max(0.04f, ((sc shr 8) and 0xFF) / 255f)
                    val sB = max(0.04f, (sc and 0xFF) / 255f)
                    normR[i] = (oR / sR).coerceIn(0f, 1.2f)
                    normG[i] = (oG / sG).coerceIn(0f, 1.2f)
                    normB[i] = (oB / sB).coerceIn(0f, 1.2f)
                }
            }

            val finalPx = if (!applyEnhanceCurve) {
                IntArray(n) { i ->
                    val rr = (normR[i] * 255f).roundToInt().coerceIn(0, 255)
                    val gg = (normG[i] * 255f).roundToInt().coerceIn(0, 255)
                    val bb = (normB[i] * 255f).roundToInt().coerceIn(0, 255)
                    (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
                }
            } else {
                applyChromaAwareEnhance(normR, normG, normB, origW, origH)
            }

            val result = Bitmap.createBitmap(finalPx, origW, origH, Bitmap.Config.ARGB_8888)
            Log.i(TAG, "gcnet ${origW}x${origH} (curve=$applyEnhanceCurve net=${mW}x${mH}) done in ${System.currentTimeMillis() - t0} ms")
            result
        } catch (t: Throwable) {
            Log.e(TAG, "GC-Net enhance failed: ${t.message}", t)
            null
        }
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
