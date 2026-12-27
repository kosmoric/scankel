package com.argonforge.argon_scanner

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Pure Android SDK + native LiteRT image engine for Scankel.
 *
 * Handles:
 * - Live CameraX YUV420 corner detection via `DocCornerDetector` (~8–15ms)
 * - Fast `inSampleSize` libjpeg-turbo decode + EXIF rotation (~30ms)
 * - Hardware-accelerated `Matrix.setPolyToPoly` perspective crop (~10ms)
 * - Downsampled illumination-map Enhance / Shadow Removal / Crisp B&W / Grayscale (~35ms)
 * - Native `Bitmap.compress` JPEG encoding (~25ms)
 */
class FastImageProcessor(context: Context) : MethodChannel.MethodCallHandler {
    private val cornerDetector = DocCornerDetector(context.applicationContext)
    private val gcdrEnhancer = GcdrNetEnhancer(context.applicationContext)
    private val executor = Executors.newFixedThreadPool(2)
    private val cornerExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "warmupDetector" -> {
                cornerExecutor.execute {
                    val ok = cornerDetector.ensureInitialized()
                    mainHandler.post { result.success(ok) }
                }
                executor.execute {
                    gcdrEnhancer.ensureInitialized()
                }
            }
            "detectCornersYuv" -> handleDetectCornersYuv(call, result)
            "prepareWarpedBase" -> handlePrepareWarpedBase(call, result)
            "enhanceReviewFromBase" -> handleEnhanceReviewFromBase(call, result)
            "prepareReviewBundle" -> handlePrepareReviewBundle(call, result)
            "filterImage" -> handleFilterImage(call, result)
            "renderAndSplitThumb" -> handleRenderAndSplitThumb(call, result)
            "normalizeImage" -> handleNormalizeImage(call, result)
            "splitBookSpread" -> handleSplitBookSpread(call, result)
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        executor.shutdown()
        cornerExecutor.shutdown()
        cornerDetector.close()
        gcdrEnhancer.close()
    }

    private fun handleDetectCornersYuv(call: MethodCall, result: MethodChannel.Result) {
        val yBytes = call.argument<ByteArray>("yBytes")
        val uBytes = call.argument<ByteArray>("uBytes")
        val vBytes = call.argument<ByteArray>("vBytes")
        val width = call.argument<Int>("width") ?: 0
        val height = call.argument<Int>("height") ?: 0
        val yRowStride = call.argument<Int>("yRowStride") ?: width
        val uvRowStride = call.argument<Int>("uvRowStride") ?: (width / 2)
        val uvPixelStride = call.argument<Int>("uvPixelStride") ?: 1
        val rotationTurns = call.argument<Int>("rotationQuarterTurns") ?: 0
        if (yBytes == null || uBytes == null || vBytes == null || width < 16 || height < 16) {
            result.success(hashMapOf("found" to false, "confidence" to 0.0, "quad" to doubleArrayOf(0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0)))
            return
        }
        cornerExecutor.execute {
            try {
                val det = cornerDetector.detectFromYuv420(
                    yBytes, uBytes, vBytes, width, height,
                    yRowStride, uvRowStride, uvPixelStride, rotationTurns,
                )
                val qDouble = DoubleArray(8) { i -> det.quad[i].toDouble() }
                val payload = hashMapOf<String, Any>(
                    "found" to det.found,
                    "confidence" to det.confidence.toDouble(),
                    "quad" to qDouble,
                )
                mainHandler.post { result.success(payload) }
            } catch (t: Throwable) {
                Log.e("FastImageProcessor", "detectCornersYuv error: ${t.message}", t)
                mainHandler.post {
                    result.success(hashMapOf("found" to false, "confidence" to 0.0, "quad" to doubleArrayOf(0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0)))
                }
            }
        }
    }

    /**
     * Stage 1 of Progressive Review (~60ms): decodes captured photo at >=3600px,
     * resolves/snaps the 4-corner quad, perspective-warps to `previewMaxDim` (2000px),
     * recycles the 12MP source immediately, and returns `warpedBaseJpg` (quality 90)
     * so the UI displays the sharp cropped Original right away while GC-Net runs.
     */
    private fun handlePrepareWarpedBase(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes") ?: run {
            result.error("ARG_ERROR", "Missing bytes", null)
            return
        }
        val previewMaxDim = call.argument<Int>("previewMaxDim") ?: 2000
        val autoDetectQuad = call.argument<Boolean>("autoDetectQuad") ?: false
        val passedQuad = parseQuadArg(call, "quad")
        val fallbackQuad = parseQuadArg(call, "fallbackQuad")

        executor.execute {
            try {
                val t0 = System.currentTimeMillis()
                val decodeCap = max(previewMaxDim * 2, 3600)
                val upright = decodeUprightDownscaled(bytes, decodeCap)
                    ?: throw IllegalArgumentException("Could not decode image bytes.")

                var effectiveQuad: FloatArray? = null
                var quadSource = "full"
                if (passedQuad != null && !isFullFrameQuad(passedQuad)) {
                    effectiveQuad = passedQuad
                    quadSource = "passed"
                } else if (autoDetectQuad) {
                    val det = cornerDetector.detectFromBitmap(upright)
                    Log.i("FastImageProcessor", "Auto quad found=${det.found} conf=${"%.3f".format(det.confidence)}")
                    val hasValidFallback = fallbackQuad != null &&
                        !isFullFrameQuad(fallbackQuad) &&
                        DocCornerDetector.isValidGeometry(fallbackQuad)
                    if (det.found && !isFullFrameQuad(det.quad) &&
                        (det.confidence >= 0.65f || !hasValidFallback)
                    ) {
                        effectiveQuad = refineQuadToEdges(upright, det.quad)
                        quadSource = "still_doccorner"
                    } else if (hasValidFallback) {
                        effectiveQuad = refineQuadToEdges(upright, fallbackQuad!!)
                        quadSource = "live_fallback"
                    }
                } else if (fallbackQuad != null && !isFullFrameQuad(fallbackQuad) && DocCornerDetector.isValidGeometry(fallbackQuad)) {
                    effectiveQuad = refineQuadToEdges(upright, fallbackQuad)
                    quadSource = "live_fallback"
                }
                Log.i("FastImageProcessor", "prepareWarpedBase quadSource=$quadSource (${upright.width}x${upright.height})")

                val warped = if (effectiveQuad != null) {
                    warpQuadNative(upright, effectiveQuad, previewMaxDim)
                } else {
                    scaleDownIfNeeded(upright, previewMaxDim)
                }
                if (warped !== upright) upright.recycle()

                val baseJpg = encodeJpeg(warped, 90)
                warped.recycle()

                val outQuad = if (effectiveQuad != null) {
                    DoubleArray(8) { i -> effectiveQuad[i].toDouble() }
                } else {
                    doubleArrayOf(0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0)
                }
                Log.i("FastImageProcessor", "prepareWarpedBase done in ${System.currentTimeMillis() - t0} ms")
                val payload = hashMapOf<String, Any>(
                    "warpedBaseJpg" to baseJpg,
                    "quad" to outQuad,
                )
                mainHandler.post { result.success(payload) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("IMG_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    /**
     * Stage 2 of Progressive Review: takes the already-cropped `warpedBaseJpg` (2000px),
     * runs GC-Net Enhance (or selected filter) + builds the 5 filter strip thumbnails.
     */
    private fun handleEnhanceReviewFromBase(call: MethodCall, result: MethodChannel.Result) {
        val baseBytes = call.argument<ByteArray>("warpedBaseJpg") ?: run {
            result.error("ARG_ERROR", "Missing warpedBaseJpg", null)
            return
        }
        val initialFilter = call.argument<String>("initialFilter") ?: "magicColor"
        val quarterTurns = call.argument<Int>("quarterTurns") ?: 0
        val previewMaxDim = call.argument<Int>("previewMaxDim") ?: 2000
        val thumbMaxDim = call.argument<Int>("thumbMaxDim") ?: 160
        @Suppress("UNCHECKED_CAST")
        val filterOrder = (call.argument<List<String>>("filterOrder"))
            ?: listOf("magicColor", "original", "shadowRemoval", "crispBw", "grayscale")

        executor.execute {
            try {
                val t0 = System.currentTimeMillis()
                val warped = decodeUprightDownscaled(baseBytes, previewMaxDim)
                    ?: throw IllegalArgumentException("Could not decode warpedBaseJpg.")
                val rotatedBase = if ((quarterTurns % 4 + 4) % 4 != 0) {
                    rotateBitmap(warped, quarterTurns)
                } else {
                    warped
                }

                val previewBmp = if (initialFilter == "original" && rotatedBase === warped) {
                    rotatedBase
                } else {
                    applyFilter(rotatedBase, initialFilter)
                }
                val previewJpg = if (previewBmp === warped && (quarterTurns % 4 + 4) % 4 == 0 && initialFilter == "original") {
                    baseBytes
                } else {
                    encodeJpeg(previewBmp, 90)
                }

                val thumbBase = scaleDownIfNeeded(rotatedBase, thumbMaxDim)
                val thumbs = HashMap<String, ByteArray>(filterOrder.size)
                for (f in filterOrder) {
                    val tb = applyFilter(thumbBase, f, allowAi = false)
                    thumbs[f] = encodeJpeg(tb, 76)
                    if (tb !== thumbBase) tb.recycle()
                }

                if (thumbBase !== rotatedBase && thumbBase !== warped) thumbBase.recycle()
                if (previewBmp !== rotatedBase && previewBmp !== warped) previewBmp.recycle()
                if (rotatedBase !== warped) rotatedBase.recycle()
                warped.recycle()

                Log.i("FastImageProcessor", "enhanceReviewFromBase done in ${System.currentTimeMillis() - t0} ms")
                val payload = hashMapOf<String, Any>(
                    "previewJpg" to previewJpg,
                    "thumbnails" to thumbs,
                )
                mainHandler.post { result.success(payload) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("IMG_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun handlePrepareReviewBundle(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes") ?: run {
            result.error("ARG_ERROR", "Missing bytes", null)
            return
        }
        val initialFilter = call.argument<String>("initialFilter") ?: "magicColor"
        val quarterTurns = call.argument<Int>("quarterTurns") ?: 0
        val previewMaxDim = call.argument<Int>("previewMaxDim") ?: 2000
        val thumbMaxDim = call.argument<Int>("thumbMaxDim") ?: 160
        val autoDetectQuad = call.argument<Boolean>("autoDetectQuad") ?: false
        val passedQuad = parseQuadArg(call, "quad")
        val fallbackQuad = parseQuadArg(call, "fallbackQuad")
        @Suppress("UNCHECKED_CAST")
        val filterOrder = (call.argument<List<String>>("filterOrder"))
            ?: listOf("magicColor", "original", "shadowRemoval", "crispBw", "grayscale")

        executor.execute {
            try {
                val t0 = System.currentTimeMillis()
                // Never downscale below 3600px BEFORE perspective crop so a 12MP photo
                // preserves full sensor sharpness inside the cropped page!
                val decodeCap = max(previewMaxDim * 2, 3600)
                val upright = decodeUprightDownscaled(bytes, decodeCap)
                    ?: throw IllegalArgumentException("Could not decode image bytes.")

                // Resolve crop quad in strict priority order:
                // 1) Explicit non-full `quad` if passed (e.g., manual crop from CropScreen)
                // 2) High-res DocCornerNet on the upright bitmap (with edge-snap refinement)
                // 3) Live preview `fallbackQuad` (with edge-snap refinement) if still missed
                // 4) Full frame
                var effectiveQuad: FloatArray? = null
                var quadSource = "full"
                if (passedQuad != null && !isFullFrameQuad(passedQuad)) {
                    effectiveQuad = passedQuad
                    quadSource = "passed"
                } else if (autoDetectQuad) {
                    val det = cornerDetector.detectFromBitmap(upright)
                    Log.i("FastImageProcessor", "Auto quad found=${det.found} conf=${"%.3f".format(det.confidence)}")
                    val hasValidFallback = fallbackQuad != null &&
                        !isFullFrameQuad(fallbackQuad) &&
                        DocCornerDetector.isValidGeometry(fallbackQuad)
                    if (det.found && !isFullFrameQuad(det.quad) &&
                        (det.confidence >= 0.65f || !hasValidFallback)
                    ) {
                        effectiveQuad = refineQuadToEdges(upright, det.quad)
                        quadSource = "still_doccorner"
                    } else if (hasValidFallback) {
                        effectiveQuad = refineQuadToEdges(upright, fallbackQuad!!)
                        quadSource = "live_fallback"
                    }
                } else if (fallbackQuad != null && !isFullFrameQuad(fallbackQuad) && DocCornerDetector.isValidGeometry(fallbackQuad)) {
                    effectiveQuad = refineQuadToEdges(upright, fallbackQuad)
                    quadSource = "live_fallback"
                }
                Log.i("FastImageProcessor", "prepareReviewBundle quadSource=$quadSource")

                val warpedRaw = if (effectiveQuad != null) {
                    warpQuadNative(upright, effectiveQuad, previewMaxDim)
                } else {
                    scaleDownIfNeeded(upright, previewMaxDim)
                }
                if (warpedRaw !== upright) upright.recycle()
                val warped = warpedRaw

                val rotatedBase = if ((quarterTurns % 4 + 4) % 4 != 0) {
                    rotateBitmap(warped, quarterTurns)
                } else {
                    warped
                }

                val baseJpg = encodeJpeg(warped, 90)
                val previewBmp = if (initialFilter == "original" && rotatedBase === warped) {
                    rotatedBase
                } else {
                    applyFilter(rotatedBase, initialFilter)
                }
                val previewJpg = if (previewBmp === warped) baseJpg else encodeJpeg(previewBmp, 90)

                val thumbBase = scaleDownIfNeeded(rotatedBase, thumbMaxDim)
                val thumbs = HashMap<String, ByteArray>(filterOrder.size)
                for (f in filterOrder) {
                    val tb = applyFilter(thumbBase, f, allowAi = false)
                    thumbs[f] = encodeJpeg(tb, 74)
                    if (tb !== thumbBase) tb.recycle()
                }

                if (thumbBase !== rotatedBase && thumbBase !== warped) thumbBase.recycle()
                if (previewBmp !== rotatedBase && previewBmp !== warped) previewBmp.recycle()
                if (rotatedBase !== warped) rotatedBase.recycle()
                warped.recycle()

                val outQuad = if (effectiveQuad != null) {
                    DoubleArray(8) { i -> effectiveQuad[i].toDouble() }
                } else {
                    doubleArrayOf(0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0)
                }
                Log.i("FastImageProcessor", "prepareReviewBundle done in ${System.currentTimeMillis() - t0} ms")
                val payload = hashMapOf<String, Any>(
                    "warpedBaseJpg" to baseJpg,
                    "previewJpg" to previewJpg,
                    "thumbnails" to thumbs,
                    "quad" to outQuad,
                )
                mainHandler.post { result.success(payload) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("IMG_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun handleFilterImage(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes") ?: run {
            result.error("ARG_ERROR", "Missing bytes", null)
            return
        }
        val filter = call.argument<String>("filter") ?: "magicColor"
        val quarterTurns = call.argument<Int>("quarterTurns") ?: 0
        val maxDim = call.argument<Int>("maxDim") ?: 1080
        val quality = call.argument<Int>("jpegQuality") ?: 85

        executor.execute {
            try {
                val base = decodeUprightDownscaled(bytes, maxDim)
                    ?: throw IllegalArgumentException("Could not decode image bytes.")
                val rotated = if ((quarterTurns % 4 + 4) % 4 != 0) rotateBitmap(base, quarterTurns) else base
                val filtered = applyFilter(rotated, filter)
                val jpg = encodeJpeg(filtered, quality)
                if (filtered !== rotated && filtered !== base) filtered.recycle()
                if (rotated !== base) rotated.recycle()
                base.recycle()
                mainHandler.post { result.success(jpg) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("IMG_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    /**
     * Book Split Mode pipeline (~80ms on Android):
     * 1. Decode full-res capture up to 3600px upright (EXIF corrected).
     * 2. Perspective-warp outer book spread quad if detected/supplied, else full frame.
     * 3. Split cleanly down the center spine (`splitRatio`) with a subtle symmetric
     *    `gutterTrimRatio` (~1.5% total center strip) so dark spine shadows don't bleed.
     * 4. Return ordered `[firstPageJpg, secondPageJpg]` (`RTL`: right -> left, `LTR`: left -> right).
     */
    private fun handleSplitBookSpread(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes") ?: run {
            result.error("ARG_ERROR", "Missing bytes", null)
            return
        }
        val splitRatio = (call.argument<Number>("splitRatio")?.toFloat() ?: 0.5f).coerceIn(0.25f, 0.75f)
        val gutterTrimRatio = (call.argument<Number>("gutterTrimRatio")?.toFloat() ?: 0.015f).coerceIn(0f, 0.08f)
        val rtlOrder = call.argument<Boolean>("rtlOrder") ?: false
        val autoDetectQuad = call.argument<Boolean>("autoDetectQuad") ?: true
        val maxSpreadDim = call.argument<Int>("maxSpreadDim") ?: 3200
        val jpegQuality = call.argument<Int>("jpegQuality") ?: 92
        val passedQuad = parseQuadArg(call, "quad")
        val fallbackQuad = parseQuadArg(call, "fallbackQuad")

        executor.execute {
            try {
                val t0 = System.currentTimeMillis()
                val decodeCap = max(maxSpreadDim, 3600)
                val upright = decodeUprightDownscaled(bytes, decodeCap)
                    ?: throw IllegalArgumentException("Could not decode book spread bytes.")

                var effectiveQuad: FloatArray? = null
                if (passedQuad != null && !isFullFrameQuad(passedQuad)) {
                    effectiveQuad = passedQuad
                } else if (autoDetectQuad) {
                    val det = cornerDetector.detectFromBitmap(upright)
                    val hasValidFallback = fallbackQuad != null &&
                        !isFullFrameQuad(fallbackQuad) &&
                        DocCornerDetector.isValidGeometry(fallbackQuad)
                    if (det.found && !isFullFrameQuad(det.quad) && det.confidence >= 0.65f) {
                        effectiveQuad = refineQuadToEdges(upright, det.quad)
                    } else if (hasValidFallback) {
                        effectiveQuad = refineQuadToEdges(upright, fallbackQuad!!)
                    }
                } else if (fallbackQuad != null && !isFullFrameQuad(fallbackQuad) && DocCornerDetector.isValidGeometry(fallbackQuad)) {
                    effectiveQuad = refineQuadToEdges(upright, fallbackQuad)
                }

                val spread = if (effectiveQuad != null) {
                    warpQuadNative(upright, effectiveQuad, maxSpreadDim)
                } else {
                    scaleDownIfNeeded(upright, maxSpreadDim)
                }
                if (spread !== upright) upright.recycle()

                val w = spread.width
                val h = spread.height
                val splitX = (w * splitRatio).roundToInt().coerceIn(24, max(24, w - 24))
                val halfGutter = ((w * gutterTrimRatio * 0.5f).roundToInt())
                    .coerceIn(0, max(0, min(splitX - 16, w - splitX - 16)))

                val leftW = (splitX - halfGutter).coerceAtLeast(16)
                val rightStart = (splitX + halfGutter).coerceAtMost(w - 16)
                val rightW = (w - rightStart).coerceAtLeast(16)

                val leftBmp = Bitmap.createBitmap(spread, 0, 0, leftW, h)
                val rightBmp = Bitmap.createBitmap(spread, rightStart, 0, rightW, h)
                spread.recycle()

                val leftJpg = encodeJpeg(leftBmp, jpegQuality)
                val rightJpg = encodeJpeg(rightBmp, jpegQuality)
                leftBmp.recycle()
                rightBmp.recycle()

                val ordered = if (rtlOrder) listOf(rightJpg, leftJpg) else listOf(leftJpg, rightJpg)
                Log.i("FastImageProcessor", "splitBookSpread (${w}x${h}, rtl=$rtlOrder, gutter=${halfGutter * 2}px) done in ${System.currentTimeMillis() - t0} ms")
                mainHandler.post { result.success(ordered) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("BOOK_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun handleNormalizeImage(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes") ?: run {
            result.error("ARG_ERROR", "Missing bytes", null)
            return
        }
        val maxDim = call.argument<Int>("maxDim") ?: 2400
        val quality = call.argument<Int>("jpegQuality") ?: 90

        executor.execute {
            try {
                val base = decodeUprightDownscaled(bytes, maxDim)
                    ?: throw IllegalArgumentException("Could not decode image bytes.")
                val jpg = encodeJpeg(base, quality)
                base.recycle()
                mainHandler.post { result.success(jpg) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("IMG_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun handleRenderAndSplitThumb(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes") ?: run {
            result.error("ARG_ERROR", "Missing bytes", null)
            return
        }
        val filter = call.argument<String>("filter") ?: "magicColor"
        val quarterTurns = call.argument<Int>("quarterTurns") ?: 0
        val maxDim = call.argument<Int>("maxDim") ?: 2400
        val jpegQuality = call.argument<Int>("jpegQuality") ?: 92
        val thumbMaxDim = call.argument<Int>("thumbMaxDim") ?: 360
        val passedQuad = parseQuadArg(call, "quad")

        executor.execute {
            try {
                // Decode at >=3600px BEFORE perspective crop so cropped pages preserve
                // full 12MP camera sharpness, then recycle `upright` immediately.
                val decodeCap = max(maxDim, 3600)
                val upright = decodeUprightDownscaled(bytes, decodeCap)
                    ?: throw IllegalArgumentException("Could not decode image bytes.")
                val origScaled = scaleDownIfNeeded(upright, maxDim)
                val origJpg = encodeJpeg(origScaled, jpegQuality)
                if (origScaled !== upright) origScaled.recycle()

                val effectiveQuad = if (passedQuad != null && !isFullFrameQuad(passedQuad)) {
                    passedQuad
                } else {
                    null
                }
                Log.i("FastImageProcessor", "renderAndSplitThumb quadSource=${if (effectiveQuad != null) "passed" else "full"} (${upright.width}x${upright.height})")
                val warped = if (effectiveQuad != null) {
                    warpQuadNative(upright, effectiveQuad, maxDim)
                } else {
                    scaleDownIfNeeded(upright, maxDim)
                }
                if (warped !== upright) upright.recycle()

                val rotated = if ((quarterTurns % 4 + 4) % 4 != 0) rotateBitmap(warped, quarterTurns) else warped
                val filtered = applyFilter(rotated, filter)
                val procJpg = if (filtered === warped && effectiveQuad == null && (quarterTurns % 4 + 4) % 4 == 0 && filter == "original") {
                    origJpg
                } else {
                    encodeJpeg(filtered, jpegQuality)
                }
                val thumbBmp = scaleDownIfNeeded(filtered, thumbMaxDim)
                val thumbJpg = encodeJpeg(thumbBmp, 80)
                val w = filtered.width
                val h = filtered.height

                if (thumbBmp !== filtered && thumbBmp !== rotated && thumbBmp !== warped) thumbBmp.recycle()
                if (filtered !== rotated && filtered !== warped) filtered.recycle()
                if (rotated !== warped) rotated.recycle()
                warped.recycle()

                val payload = hashMapOf<String, Any>(
                    "originalJpg" to origJpg,
                    "jpegBytes" to procJpg,
                    "thumbnailBytes" to thumbJpg,
                    "width" to w,
                    "height" to h,
                )
                mainHandler.post { result.success(payload) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("IMG_ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    /**
     * Safely parses an 8-element normalized quad argument from Flutter's StandardMessageCodec
     * whether Dart passed a `Float64List` (`DoubleArray`), `Float32List` (`FloatArray`),
     * or `List<double>` (`ArrayList<Double>`), without risking a `ClassCastException`.
     */
    private fun parseQuadArg(call: MethodCall, key: String): FloatArray? {
        val raw = call.argument<Any?>(key) ?: return null
        return when (raw) {
            is DoubleArray -> if (raw.size == 8) FloatArray(8) { raw[it].toFloat() } else null
            is FloatArray -> if (raw.size == 8) raw.copyOf() else null
            is List<*> -> {
                if (raw.size != 8) return null
                val out = FloatArray(8)
                for (i in 0 until 8) {
                    val v = raw[i] as? Number ?: return null
                    out[i] = v.toFloat()
                }
                out
            }
            else -> null
        }
    }

    private fun isFullFrameQuad(q: FloatArray): Boolean {
        return q[0] <= 0.01f && q[1] <= 0.01f &&
            q[2] >= 0.99f && q[3] <= 0.01f &&
            q[4] >= 0.99f && q[5] >= 0.99f &&
            q[6] <= 0.01f && q[7] >= 0.99f
    }

    /**
     * Hardware-fast 4-corner perspective warp via Android `Matrix.setPolyToPoly`
     * (~10ms on CPU/Skia instead of 2–5 seconds in pure Dart).
     */
    private fun warpQuadNative(src: Bitmap, q: FloatArray, maxOutDim: Int): Bitmap {
        val sw = src.width.toFloat()
        val sh = src.height.toFloat()
        val sx0 = q[0] * sw; val sy0 = q[1] * sh
        val sx1 = q[2] * sw; val sy1 = q[3] * sh
        val sx2 = q[4] * sw; val sy2 = q[5] * sh
        val sx3 = q[6] * sw; val sy3 = q[7] * sh

        val topW = hypot(sx1 - sx0, sy1 - sy0)
        val botW = hypot(sx2 - sx3, sy2 - sy3)
        val leftH = hypot(sx3 - sx0, sy3 - sy0)
        val rightH = hypot(sx2 - sx1, sy2 - sy1)
        var outW = max(topW, botW).roundToInt().coerceAtLeast(32)
        var outH = max(leftH, rightH).roundToInt().coerceAtLeast(32)

        val maxSide = max(outW, outH)
        if (maxOutDim > 0 && maxSide > maxOutDim) {
            val scale = maxOutDim.toFloat() / maxSide.toFloat()
            outW = max(32, (outW * scale).roundToInt())
            outH = max(32, (outH * scale).roundToInt())
        }

        val srcPts = floatArrayOf(sx0, sy0, sx1, sy1, sx2, sy2, sx3, sy3)
        val dstPts = floatArrayOf(0f, 0f, outW.toFloat(), 0f, outW.toFloat(), outH.toFloat(), 0f, outH.toFloat())
        val matrix = Matrix()
        if (!matrix.setPolyToPoly(srcPts, 0, dstPts, 0, 4)) {
            return src
        }
        val out = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
        canvas.drawBitmap(src, matrix, paint)
        return out
    }

    private fun decodeUprightDownscaled(bytes: ByteArray, maxDim: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val rawW = bounds.outWidth
        val rawH = bounds.outHeight
        if (rawW <= 0 || rawH <= 0) return null

        var sample = 1
        val maxRaw = max(rawW, rawH)
        if (maxDim > 0) {
            while (maxRaw / (sample * 2) >= maxDim) {
                sample *= 2
            }
        }

        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts) ?: return null
        val exifDeg = readExifRotationDegrees(bytes)
        val oriented = if (exifDeg != 0) rotateBitmapDegrees(decoded, exifDeg.toFloat()) else decoded
        if (oriented !== decoded) decoded.recycle()

        val scaled = scaleDownIfNeeded(oriented, maxDim)
        if (scaled !== oriented) oriented.recycle()
        return scaled
    }

    private fun readExifRotationDegrees(bytes: ByteArray): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return 0
        return try {
            val exif = ExifInterface(ByteArrayInputStream(bytes))
            when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
        } catch (_: Throwable) {
            0
        }
    }

    private fun rotateBitmap(src: Bitmap, quarterTurns: Int): Bitmap {
        val turns = ((quarterTurns % 4) + 4) % 4
        if (turns == 0) return src
        return rotateBitmapDegrees(src, turns * 90f)
    }

    private fun rotateBitmapDegrees(src: Bitmap, degrees: Float): Bitmap {
        val m = Matrix().apply { postRotate(degrees) }
        return Bitmap.createBitmap(src, 0, 0, src.width, src.height, m, true)
    }

    private fun scaleDownIfNeeded(src: Bitmap, maxDim: Int): Bitmap {
        if (maxDim <= 0) return src
        val w = src.width
        val h = src.height
        val maxSide = max(w, h)
        if (maxSide <= maxDim) return src
        val scale = maxDim.toFloat() / maxSide.toFloat()
        val nw = max(1, (w * scale).roundToInt())
        val nh = max(1, (h * scale).roundToInt())
        return Bitmap.createScaledBitmap(src, nw, nh, true)
    }

    private fun encodeJpeg(bmp: Bitmap, quality: Int): ByteArray {
        val baos = ByteArrayOutputStream(64 * 1024)
        bmp.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(40, 98), baos)
        return baos.toByteArray()
    }

    private fun applyFilter(src: Bitmap, filterName: String, allowAi: Boolean = true): Bitmap {
        return when (filterName) {
            "original" -> src
            "magicColor" -> {
                if (allowAi) {
                    gcdrEnhancer.enhance(src, applyEnhanceCurve = true) ?: applyMagicColor(src)
                } else {
                    applyMagicColor(src)
                }
            }
            "shadowRemoval" -> {
                if (allowAi) {
                    gcdrEnhancer.enhance(src, applyEnhanceCurve = false) ?: applyShadowRemoval(src)
                } else {
                    applyShadowRemoval(src)
                }
            }
            "crispBw" -> applyCrispBw(src)
            "grayscale" -> applyGrayscaleAutoLevels(src)
            else -> src
        }
    }

    /**
     * Builds a tiny smoothed local illumination map (`gw x gh`, ~60–120px long edge).
     * ~100x faster and uses ~100x less RAM than a full-res integral image while
     * producing completely smooth, halo-free illumination normalization.
     */
    private fun buildIlluminationMap(
        pixels: IntArray,
        w: Int,
        h: Int,
        targetLongSide: Int = 72,
    ): Triple<Int, Int, FloatArray> {
        val maxSide = max(w, h).toFloat()
        val scale = (targetLongSide.toFloat() / maxSide).coerceAtMost(1f)
        val gw = max(8, (w * scale).roundToInt())
        val gh = max(8, (h * scale).roundToInt())
        val grid = FloatArray(gw * gh)

        val cellW = w.toFloat() / gw
        val cellH = h.toFloat() / gh

        // Take 85th-percentile-like bright representative per cell (fast max-avg blend)
        // so dark text lines never drag down the estimated paper brightness!
        for (gy in 0 until gh) {
            val y0 = (gy * cellH).toInt().coerceIn(0, h - 1)
            val y1 = min(h, max(y0 + 1, ((gy + 1) * cellH).toInt()))
            val sy = max(1, (y1 - y0) / 4)
            for (gx in 0 until gw) {
                val x0 = (gx * cellW).toInt().coerceIn(0, w - 1)
                val x1 = min(w, max(x0 + 1, ((gx + 1) * cellW).toInt()))
                val sx = max(1, (x1 - x0) / 4)

                var sum = 0f
                var maxL = 0f
                var cnt = 0
                var y = y0
                while (y < y1) {
                    val row = y * w
                    var x = x0
                    while (x < x1) {
                        val c = pixels[row + x]
                        val r = (c shr 16) and 0xFF
                        val g = (c shr 8) and 0xFF
                        val b = c and 0xFF
                        val luma = 0.2126f * r + 0.7152f * g + 0.0722f * b
                        sum += luma
                        if (luma > maxL) maxL = luma
                        cnt++
                        x += sx
                    }
                    y += sy
                }
                val avg = if (cnt > 0) sum / cnt else 200f
                grid[gy * gw + gx] = avg * 0.45f + maxL * 0.55f
            }
        }

        // Two fast separable 5-tap box smoothing passes to eliminate any block seams.
        val tmp = FloatArray(gw * gh)
        repeat(2) {
            for (y in 0 until gh) {
                val row = y * gw
                for (x in 0 until gw) {
                    var acc = 0f
                    var cnt = 0
                    for (k in -2..2) {
                        val xx = (x + k).coerceIn(0, gw - 1)
                        acc += grid[row + xx]
                        cnt++
                    }
                    tmp[row + x] = acc / cnt
                }
            }
            for (y in 0 until gh) {
                for (x in 0 until gw) {
                    var acc = 0f
                    var cnt = 0
                    for (k in -2..2) {
                        val yy = (y + k).coerceIn(0, gh - 1)
                        acc += tmp[yy * gw + x]
                        cnt++
                    }
                    grid[y * gw + x] = acc / cnt
                }
            }
        }
        return Triple(gw, gh, grid)
    }

    private fun sampleBilinear(
        grid: FloatArray,
        gw: Int,
        gh: Int,
        u: Float,
        v: Float,
    ): Float {
        val fx = (u * (gw - 1)).coerceIn(0f, (gw - 1).toFloat())
        val fy = (v * (gh - 1)).coerceIn(0f, (gh - 1).toFloat())
        val x0 = fx.toInt()
        val y0 = fy.toInt()
        val x1 = min(gw - 1, x0 + 1)
        val y1 = min(gh - 1, y0 + 1)
        val tx = fx - x0
        val ty = fy - y0
        val a = grid[y0 * gw + x0]
        val b = grid[y0 * gw + x1]
        val c = grid[y1 * gw + x0]
        val d = grid[y1 * gw + x1]
        val top = a + (b - a) * tx
        val bot = c + (d - c) * tx
        return top + (bot - top) * ty
    }

    /**
     * Builds a smooth per-channel local PAPER-COLOR background map at ~240px long edge
     * using separable morphological dilation (sliding window max) + 2 box-blur passes.
     *
     * Unlike a coarse luminance average, dilation grabs the bright paper color
     * *between* text strokes — removing shadows, yellow/blue tint, and uneven light
     * while keeping thin printed Kurdish/Arabic/English text dark and razor crisp.
     */
    private fun buildMorphPaperBackground(
        pixels: IntArray,
        w: Int,
        h: Int,
    ): Triple<Int, Int, FloatArray> {
        val maxSide = max(w, h).toFloat()
        val target = 240f
        val scale = (target / maxSide).coerceAtMost(1f)
        val gw = max(24, (w * scale).roundToInt())
        val gh = max(24, (h * scale).roundToInt())
        val nG = gw * gh

        // Downsample to interleaved RGB FloatArray [r, g, b, ...]
        val sr = FloatArray(nG)
        val sg = FloatArray(nG)
        val sb = FloatArray(nG)
        val cellW = w.toFloat() / gw
        val cellH = h.toFloat() / gh
        for (gy in 0 until gh) {
            val y = ((gy + 0.5f) * cellH).toInt().coerceIn(0, h - 1)
            val row = y * w
            val gRow = gy * gw
            for (gx in 0 until gw) {
                val x = ((gx + 0.5f) * cellW).toInt().coerceIn(0, w - 1)
                val c = pixels[row + x]
                sr[gRow + gx] = ((c shr 16) and 0xFF).toFloat()
                sg[gRow + gx] = ((c shr 8) and 0xFF).toFloat()
                sb[gRow + gx] = (c and 0xFF).toFloat()
            }
        }

        // Separable max dilation (radius ~ 2.4% of grid long side -> ~6px @ 240px).
        val dilR = max(4, (max(gw, gh) * 0.025f).roundToInt())
        val tmpR = FloatArray(nG); val tmpG = FloatArray(nG); val tmpB = FloatArray(nG)
        for (y in 0 until gh) {
            val row = y * gw
            for (x in 0 until gw) {
                var mr = 0f; var mg = 0f; var mb = 0f
                val x0 = max(0, x - dilR); val x1 = min(gw - 1, x + dilR)
                for (xx in x0..x1) {
                    val i = row + xx
                    if (sr[i] > mr) mr = sr[i]
                    if (sg[i] > mg) mg = sg[i]
                    if (sb[i] > mb) mb = sb[i]
                }
                val o = row + x
                tmpR[o] = mr; tmpG[o] = mg; tmpB[o] = mb
            }
        }
        val dR = FloatArray(nG); val dG = FloatArray(nG); val dB = FloatArray(nG)
        for (y in 0 until gh) {
            val y0 = max(0, y - dilR); val y1 = min(gh - 1, y + dilR)
            val row = y * gw
            for (x in 0 until gw) {
                var mr = 0f; var mg = 0f; var mb = 0f
                for (yy in y0..y1) {
                    val i = yy * gw + x
                    if (tmpR[i] > mr) mr = tmpR[i]
                    if (tmpG[i] > mg) mg = tmpG[i]
                    if (tmpB[i] > mb) mb = tmpB[i]
                }
                val o = row + x
                dR[o] = mr; dG[o] = mg; dB[o] = mb
            }
        }

        // Two separable box-blur passes to make shadow-boundary transitions seamless.
        val blurR = max(3, dilR)
        repeat(2) {
            for (y in 0 until gh) {
                val row = y * gw
                for (x in 0 until gw) {
                    val x0 = max(0, x - blurR); val x1 = min(gw - 1, x + blurR)
                    val cnt = (x1 - x0 + 1).toFloat()
                    var ar = 0f; var ag = 0f; var ab = 0f
                    for (xx in x0..x1) {
                        val i = row + xx
                        ar += dR[i]; ag += dG[i]; ab += dB[i]
                    }
                    val o = row + x
                    tmpR[o] = ar / cnt; tmpG[o] = ag / cnt; tmpB[o] = ab / cnt
                }
            }
            for (y in 0 until gh) {
                val y0 = max(0, y - blurR); val y1 = min(gh - 1, y + blurR)
                val cnt = (y1 - y0 + 1).toFloat()
                val row = y * gw
                for (x in 0 until gw) {
                    var ar = 0f; var ag = 0f; var ab = 0f
                    for (yy in y0..y1) {
                        val i = yy * gw + x
                        ar += tmpR[i]; ag += tmpG[i]; ab += tmpB[i]
                    }
                    val o = row + x
                    dR[o] = ar / cnt; dG[o] = ag / cnt; dB[o] = ab / cnt
                }
            }
        }

        // Pack interleaved RGB [r0, g0, b0, r1, g1, b1, ...]
        val packed = FloatArray(nG * 3)
        for (i in 0 until nG) {
            packed[i * 3] = dR[i]
            packed[i * 3 + 1] = dG[i]
            packed[i * 3 + 2] = dB[i]
        }
        return Triple(gw, gh, packed)
    }

    /**
     * Lightweight Sobel edge-snap refinement for still captures.
     * Nudges each edge along its normal (±3.5% of image size) only when a strong,
     * coherent border ridge exists parallel to the predicted edge; otherwise keeps
     * DocCornerNet's edge untouched.
     */
    private fun refineQuadToEdges(src: Bitmap, quad: FloatArray): FloatArray {
        return try {
            val targetMax = 360f
            val scale = (targetMax / max(src.width, src.height)).coerceAtMost(1f)
            val sw = max(64, (src.width * scale).roundToInt())
            val sh = max(64, (src.height * scale).roundToInt())
            val small = if (sw == src.width && sh == src.height) src else Bitmap.createScaledBitmap(src, sw, sh, true)
            val px = IntArray(sw * sh)
            small.getPixels(px, 0, sw, 0, 0, sw, sh)
            if (small !== src) small.recycle()

            val gray = FloatArray(sw * sh) { i ->
                val c = px[i]
                0.299f * ((c shr 16) and 0xFF) + 0.587f * ((c shr 8) and 0xFF) + 0.114f * (c and 0xFF)
            }

            // Compute signed Sobel gradients gx, gy.
            val gx = FloatArray(sw * sh)
            val gy = FloatArray(sw * sh)
            for (y in 1 until sh - 1) {
                val rM = (y - 1) * sw
                val r0 = y * sw
                val rP = (y + 1) * sw
                for (x in 1 until sw - 1) {
                    val idx = r0 + x
                    gx[idx] = -gray[rM + x - 1] + gray[rM + x + 1] -
                        2f * gray[r0 + x - 1] + 2f * gray[r0 + x + 1] -
                        gray[rP + x - 1] + gray[rP + x + 1]
                    gy[idx] = -gray[rM + x - 1] - 2f * gray[rM + x] - gray[rM + x + 1] +
                        gray[rP + x - 1] + 2f * gray[rP + x] + gray[rP + x + 1]
                }
            }

            val cx = (quad[0] + quad[2] + quad[4] + quad[6]) * 0.25f
            val cy = (quad[1] + quad[3] + quad[5] + quad[7]) * 0.25f
            val maxShiftPx = max(4, (max(sw, sh) * 0.035f).roundToInt())

            // For each edge, find shifted line (px, py) + t*(dx, dy) in normalized coords.
            val linePts = Array(4) { FloatArray(2) }
            val lineDirs = Array(4) { FloatArray(2) }
            var anyMoved = false

            for (i in 0 until 4) {
                val ax = quad[i * 2]
                val ay = quad[i * 2 + 1]
                val bx = quad[((i + 1) % 4) * 2]
                val by = quad[((i + 1) % 4) * 2 + 1]
                val ex = bx - ax
                val ey = by - ay
                val len = kotlin.math.hypot(ex, ey)
                if (len < 0.08f) return quad

                val dx = ex / len
                val dy = ey / len
                var nx = -dy
                var ny = dx
                // Orient normal outward from centroid.
                val mx = (ax + bx) * 0.5f
                val my = (ay + by) * 0.5f
                if (nx * (mx - cx) + ny * (my - cy) < 0f) {
                    nx = -nx; ny = -ny
                }

                var bestOffset = 0
                var bestScore = 0f
                var baseScore = 0f
                val samples = 15

                for (off in -maxShiftPx..maxShiftPx) {
                    val ox = (off * nx) / sw
                    val oy = (off * ny) / sh
                    var sum = 0f
                    var coherent = 0
                    for (s in 0 until samples) {
                        val t = 0.12f + 0.76f * (s.toFloat() / (samples - 1))
                        val ix = ((ax + ex * t + ox) * (sw - 1)).roundToInt()
                        val iy = ((ay + ey * t + oy) * (sh - 1)).roundToInt()
                        if (ix !in 1 until sw - 1 || iy !in 1 until sh - 1) continue
                        val gi = iy * sw + ix
                        val proj = kotlin.math.abs(gx[gi] * nx + gy[gi] * ny)
                        sum += proj
                        if (proj > 22f) coherent++
                    }
                    val avg = sum / samples
                    if (off == 0) baseScore = avg
                    // Mild preference for staying close to DocCornerNet's edge when tied.
                    val penalized = avg - kotlin.math.abs(off) * 0.35f
                    if (coherent >= (samples * 0.6f).toInt() && penalized > bestScore) {
                        bestScore = penalized
                        bestOffset = off
                    }
                }

                val shiftNorm = if (bestOffset != 0 && bestScore >= max(30f, baseScore * 1.18f)) {
                    anyMoved = true
                    bestOffset * 0.85f
                } else {
                    0f
                }
                linePts[i][0] = ax + (shiftNorm * nx) / sw
                linePts[i][1] = ay + (shiftNorm * ny) / sh
                lineDirs[i][0] = dx
                lineDirs[i][1] = dy
            }

            if (!anyMoved) return quad

            // Intersect adjacent shifted edges to recover the 4 refined corners.
            val refined = FloatArray(8)
            for (i in 0 until 4) {
                val prev = (i + 3) % 4
                val p1x = linePts[prev][0]; val p1y = linePts[prev][1]
                val d1x = lineDirs[prev][0]; val d1y = lineDirs[prev][1]
                val p2x = linePts[i][0]; val p2y = linePts[i][1]
                val d2x = lineDirs[i][0]; val d2y = lineDirs[i][1]
                val det = d1x * d2y - d1y * d2x
                if (kotlin.math.abs(det) < 1e-4f) return quad
                val t = ((p2x - p1x) * d2y - (p2y - p1y) * d2x) / det
                val rx = (p1x + d1x * t).coerceIn(0f, 1f)
                val ry = (p1y + d1y * t).coerceIn(0f, 1f)
                if (kotlin.math.hypot(rx - quad[i * 2], ry - quad[i * 2 + 1]) > 0.055f) return quad
                refined[i * 2] = rx
                refined[i * 2 + 1] = ry
            }

            if (DocCornerDetector.isValidGeometry(refined)) refined else quad
        } catch (_: Throwable) {
            quad
        }
    }

    private fun applyMagicColor(src: Bitmap): Bitmap {
        val w = src.width
        val h = src.height
        val n = w * h
        val pixels = IntArray(n)
        src.getPixels(pixels, 0, w, 0, 0, w, h)

        // 1. Per-channel morphological paper-color background map.
        val (gw, gh, bg) = buildMorphPaperBackground(pixels, w, h)
        val nG = gw * gh
        val bgLuma = FloatArray(nG) { i ->
            0.299f * bg[i * 3] + 0.587f * bg[i * 3 + 1] + 0.114f * bg[i * 3 + 2]
        }
        bgLuma.sort()
        val paperRef = max(65f, bgLuma[(nG * 0.88f).toInt().coerceIn(0, nG - 1)])

        val invW = if (w > 1) 1f / (w - 1) else 0f
        val invH = if (h > 1) 1f / (h - 1) else 0f
        val normR = FloatArray(n)
        val normG = FloatArray(n)
        val normB = FloatArray(n)

        var idx = 0
        for (y in 0 until h) {
            val fy = (y * invH * (gh - 1)).coerceIn(0f, (gh - 1).toFloat())
            val y0 = fy.toInt()
            val y1 = min(gh - 1, y0 + 1)
            val ty = fy - y0
            val gRow0 = y0 * gw
            val gRow1 = y1 * gw
            for (x in 0 until w) {
                val fx = (x * invW * (gw - 1)).coerceIn(0f, (gw - 1).toFloat())
                val x0 = fx.toInt()
                val x1 = min(gw - 1, x0 + 1)
                val tx = fx - x0
                val i00 = (gRow0 + x0) * 3
                val i10 = (gRow0 + x1) * 3
                val i01 = (gRow1 + x0) * 3
                val i11 = (gRow1 + x1) * 3

                val brTop = bg[i00] + (bg[i10] - bg[i00]) * tx
                val brBot = bg[i01] + (bg[i11] - bg[i01]) * tx
                val bgR = max(35f, brTop + (brBot - brTop) * ty)

                val bgTop = bg[i00 + 1] + (bg[i10 + 1] - bg[i00 + 1]) * tx
                val bgBot = bg[i01 + 1] + (bg[i11 + 1] - bg[i01 + 1]) * tx
                val bgG = max(35f, bgTop + (bgBot - bgTop) * ty)

                val bbTop = bg[i00 + 2] + (bg[i10 + 2] - bg[i00 + 2]) * tx
                val bbBot = bg[i01 + 2] + (bg[i11 + 2] - bg[i01 + 2]) * tx
                val bgB = max(35f, bbTop + (bbBot - bbTop) * ty)

                val localL = 0.299f * bgR + 0.587f * bgG + 0.114f * bgB
                val darkMask = ((localL / paperRef - 0.35f) / 0.35f).coerceIn(0.25f, 1f)
                val effR = max(35f, paperRef * (1f - darkMask) + bgR * darkMask)
                val effG = max(35f, paperRef * (1f - darkMask) + bgG * darkMask)
                val effB = max(35f, paperRef * (1f - darkMask) + bgB * darkMask)

                val c = pixels[idx]
                normR[idx] = (((c shr 16) and 0xFF) / effR).coerceIn(0f, 1.2f)
                normG[idx] = (((c shr 8) and 0xFF) / effG).coerceIn(0f, 1.2f)
                normB[idx] = ((c and 0xFF) / effB).coerceIn(0f, 1.2f)
                idx++
            }
        }

        // 2. Shared chroma-aware dual-curve + adaptive white-point + 5-tap thresholded unsharp.
        val out = GcdrNetEnhancer.applyChromaAwareEnhance(normR, normG, normB, w, h)
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
    }

    private fun applyShadowRemoval(src: Bitmap): Bitmap {
        val w = src.width
        val h = src.height
        val n = w * h
        val pixels = IntArray(n)
        src.getPixels(pixels, 0, w, 0, 0, w, h)

        val (gw, gh, illum) = buildIlluminationMap(pixels, w, h, 64)
        var maxBg = 220f
        for (v in illum) if (v > maxBg) maxBg = v
        val target = min(252f, max(232f, maxBg))

        val invW = if (w > 1) 1f / (w - 1) else 0f
        val invH = if (h > 1) 1f / (h - 1) else 0f
        val out = IntArray(n)

        var idx = 0
        for (y in 0 until h) {
            val v = y * invH
            for (x in 0 until w) {
                val c = pixels[idx]
                val bg = max(42f, sampleBilinear(illum, gw, gh, x * invW, v))
                val gain = (target / bg).coerceIn(0.92f, 2.2f)
                val rr = (((c shr 16) and 0xFF) * gain).roundToInt().coerceIn(0, 255)
                val gg = (((c shr 8) and 0xFF) * gain).roundToInt().coerceIn(0, 255)
                val bb = ((c and 0xFF) * gain).roundToInt().coerceIn(0, 255)
                out[idx++] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
            }
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
    }

    private fun applyCrispBw(src: Bitmap): Bitmap {
        val w = src.width
        val h = src.height
        val n = w * h
        val pixels = IntArray(n)
        src.getPixels(pixels, 0, w, 0, 0, w, h)

        // Downsampled illumination threshold + tight local ink contrast.
        val (gw, gh, illum) = buildIlluminationMap(pixels, w, h, 96)
        val invW = if (w > 1) 1f / (w - 1) else 0f
        val invH = if (h > 1) 1f / (h - 1) else 0f
        val out = IntArray(n)

        var idx = 0
        for (y in 0 until h) {
            val v = y * invH
            for (x in 0 until w) {
                val c = pixels[idx]
                val r = (c shr 16) and 0xFF
                val g = (c shr 8) and 0xFF
                val b = c and 0xFF
                val luma = 0.2126f * r + 0.7152f * g + 0.0722f * b
                val bg = sampleBilinear(illum, gw, gh, x * invW, v)
                val thr = bg * 0.80f - 6f
                val diff = luma - thr
                val vOut = when {
                    diff >= 10f -> 255
                    diff <= -8f -> 0
                    else -> (((diff + 8f) / 18f) * 255f).roundToInt().coerceIn(0, 255)
                }
                out[idx++] = (0xFF shl 24) or (vOut shl 16) or (vOut shl 8) or vOut
            }
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
    }

    private fun applyGrayscaleAutoLevels(src: Bitmap): Bitmap {
        val w = src.width
        val h = src.height
        val n = w * h
        val pixels = IntArray(n)
        src.getPixels(pixels, 0, w, 0, 0, w, h)

        val hist = IntArray(256)
        val gray = IntArray(n)
        for (i in 0 until n) {
            val c = pixels[i]
            val v = (0.2126f * ((c shr 16) and 0xFF) +
                0.7152f * ((c shr 8) and 0xFF) +
                0.0722f * (c and 0xFF)).roundToInt().coerceIn(0, 255)
            gray[i] = v
            hist[v]++
        }
        var low = 0
        var high = 255
        var acc = 0
        val loT = (n * 0.01f).toInt()
        for (i in 0..255) {
            acc += hist[i]
            if (acc >= loT) {
                low = i
                break
            }
        }
        acc = 0
        for (i in 255 downTo 0) {
            acc += hist[i]
            if (acc >= loT) {
                high = i
                break
            }
        }
        val range = max(1, high - low).toFloat()
        val lut = IntArray(256) { i ->
            (((i - low) * 255f) / range).roundToInt().coerceIn(0, 255)
        }
        val out = IntArray(n)
        for (i in 0 until n) {
            val v = lut[gray[i]]
            out[i] = (0xFF shl 24) or (v shl 16) or (v shl 8) or v
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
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

                val blurR = (cR * 4 + ((t shr 16) and 0xFF) + ((b shr 16) and 0xFF) + ((l shr 16) and 0xFF) + ((r shr 16) and 0xFF)) * 0.125f
                val blurG = (cG * 4 + ((t shr 8) and 0xFF) + ((b shr 8) and 0xFF) + ((l shr 8) and 0xFF) + ((r shr 8) and 0xFF)) * 0.125f
                val blurB = (cB * 4 + (t and 0xFF) + (b and 0xFF) + (l and 0xFF) + (r and 0xFF)) * 0.125f

                val oR = (cR + (cR - blurR) * amount).roundToInt().coerceIn(0, 255)
                val oG = (cG + (cG - blurG) * amount).roundToInt().coerceIn(0, 255)
                val oB = (cB + (cB - blurB) * amount).roundToInt().coerceIn(0, 255)
                out[ci] = (0xFF shl 24) or (oR shl 16) or (oG shl 8) or oB
            }
        }
        return out
    }
}
