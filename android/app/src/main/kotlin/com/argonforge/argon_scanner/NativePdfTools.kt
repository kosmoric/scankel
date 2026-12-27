package com.argonforge.argon_scanner

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.AccessPermission
import com.tom_roush.pdfbox.pdmodel.encryption.StandardProtectionPolicy
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.bouncycastle.jce.provider.BouncyCastleProvider
import java.io.File
import java.security.SecureRandom
import java.security.Security
import java.util.concurrent.Executors

/**
 * 100% offline Android PDF encryption bridge built on Apache-2.0 `pdfbox-android`.
 *
 * Streams input/output PDFs directly from disk without rasterizing or loading
 * page bitmaps into memory, supporting PDF 1.4–1.7 (including `/ObjStm` & `/XRef`)
 * with AES-256 (falling back to AES-128 if a device JCE policy restricts 256-bit).
 */
class NativePdfTools(private val appContext: Context) : MethodChannel.MethodCallHandler {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var initialized = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "protectPdfFile" -> handleProtectPdfFile(call, result)
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        executor.shutdown()
    }

    private fun ensureInitialized() {
        if (!initialized) {
            synchronized(this) {
                if (!initialized) {
                    PDFBoxResourceLoader.init(appContext)
                    val existing = Security.getProvider(BouncyCastleProvider.PROVIDER_NAME)
                    if (existing == null || existing !is BouncyCastleProvider) {
                        Security.removeProvider(BouncyCastleProvider.PROVIDER_NAME)
                        Security.insertProviderAt(BouncyCastleProvider(), 1)
                    }
                    initialized = true
                }
            }
        }
    }

    private fun handleProtectPdfFile(call: MethodCall, result: MethodChannel.Result) {
        val inputPath = call.argument<String>("inputPath")
        val outputPath = call.argument<String>("outputPath")
        val userPassword = call.argument<String>("userPassword")
        val ownerPasswordArg = call.argument<String>("ownerPassword")

        if (inputPath.isNullOrBlank() || outputPath.isNullOrBlank() || userPassword.isNullOrEmpty()) {
            result.error("ARG_ERROR", "Missing inputPath, outputPath, or userPassword", null)
            return
        }

        executor.execute {
            try {
                ensureInitialized()
                val inFile = File(inputPath)
                if (!inFile.exists()) {
                    throw IllegalArgumentException("Input PDF not found: $inputPath")
                }
                val outFile = File(outputPath)
                outFile.parentFile?.mkdirs()

                val ownerPassword = if (!ownerPasswordArg.isNullOrEmpty()) {
                    ownerPasswordArg
                } else {
                    val bytes = ByteArray(16)
                    SecureRandom().nextBytes(bytes)
                    bytes.joinToString("") { "%02x".format(it) }
                }

                var usedKeyBits = 256
                try {
                    encryptWithKeyLength(inFile, outFile, userPassword, ownerPassword, 256)
                } catch (e: Throwable) {
                    Log.w("NativePdfTools", "AES-256 fallback to AES-128: ${e.message}")
                    usedKeyBits = 128
                    encryptWithKeyLength(inFile, outFile, userPassword, ownerPassword, 128)
                }

                val payload = hashMapOf<String, Any>(
                    "outputPath" to outFile.absolutePath,
                    "sizeBytes" to outFile.length(),
                    "algorithm" to "AES-$usedKeyBits",
                )
                mainHandler.post { result.success(payload) }
            } catch (t: Throwable) {
                Log.e("NativePdfTools", "protectPdfFile failed: ${t.message}", t)
                mainHandler.post { result.error("PDF_PROTECT_ERR", t.message ?: t.toString(), null) }
            }
        }
    }

    private fun encryptWithKeyLength(
        inFile: File,
        outFile: File,
        userPassword: String,
        ownerPassword: String,
        keyLength: Int,
    ) {
        PDDocument.load(inFile).use { doc ->
            val ap = AccessPermission().apply {
                setCanPrint(true)
                setCanPrintDegraded(true)
                setCanExtractContent(true)
                setCanModify(false)
            }
            val policy = StandardProtectionPolicy(ownerPassword, userPassword, ap).apply {
                encryptionKeyLength = keyLength
                isPreferAES = true
                permissions = ap
            }
            doc.protect(policy)
            doc.save(outFile)
        }
    }
}
