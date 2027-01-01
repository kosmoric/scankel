package com.argonforge.argon_scanner

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.multipdf.PDFMergerUtility
import com.tom_roush.pdfbox.multipdf.Splitter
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
 * Private on-device Android PDF engine built on Apache-2.0 `pdfbox-android`.
 *
 * Streams input/output PDFs directly from disk without rasterizing or loading
 * page bitmaps into memory:
 * - `protectPdfFile`: AES-256 (AES-128 fallback) preserving PDF 1.4–1.7 vectors & `/ObjStm`
 * - `mergePdfFiles`: Vector-preserving `PDFMergerUtility` with optional AES-256 encryption
 * - `splitPdfFile`: Vector-preserving `Splitter` into single-page PDFs with optional encryption
 */
class NativePdfTools(private val appContext: Context) : MethodChannel.MethodCallHandler {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var initialized = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "protectPdfFile" -> handleProtectPdfFile(call, result)
            "mergePdfFiles" -> handleMergePdfFiles(call, result)
            "splitPdfFile" -> handleSplitPdfFile(call, result)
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
                    // Never displace Android's Conscrypt/AndroidOpenSSL at provider index 1
                    // (doing so breaks HTTPS/TLS handshakes on Android 9–15). Append BC only if absent.
                    if (Security.getProvider(BouncyCastleProvider.PROVIDER_NAME) == null) {
                        Security.addProvider(BouncyCastleProvider())
                    }
                    initialized = true
                }
            }
        }
    }

    private fun randomOwnerPassword(): String {
        val bytes = ByteArray(16)
        SecureRandom().nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private fun protectDocument(
        doc: PDDocument,
        userPassword: String,
        ownerPassword: String,
        keyLength: Int,
    ) {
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
    }

    private fun savePossiblyEncrypted(
        doc: PDDocument,
        outFile: File,
        userPassword: String?,
        ownerPassword: String?,
    ): String {
        if (userPassword.isNullOrEmpty()) {
            doc.save(outFile)
            return "none"
        }
        val owner = if (!ownerPassword.isNullOrEmpty()) ownerPassword else randomOwnerPassword()
        return try {
            protectDocument(doc, userPassword, owner, 256)
            doc.save(outFile)
            "AES-256"
        } catch (e: Throwable) {
            Log.w("NativePdfTools", "AES-256 fallback to AES-128: ${e.message}")
            protectDocument(doc, userPassword, owner, 128)
            doc.save(outFile)
            "AES-128"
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
                    randomOwnerPassword()
                }

                var algo = "AES-256"
                try {
                    PDDocument.load(inFile, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                        protectDocument(doc, userPassword, ownerPassword, 256)
                        doc.save(outFile)
                    }
                } catch (e: Throwable) {
                    Log.w("NativePdfTools", "AES-256 fallback to AES-128: ${e.message}")
                    algo = "AES-128"
                    PDDocument.load(inFile, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                        protectDocument(doc, userPassword, ownerPassword, 128)
                        doc.save(outFile)
                    }
                }

                val payload = hashMapOf<String, Any>(
                    "outputPath" to outFile.absolutePath,
                    "sizeBytes" to outFile.length(),
                    "algorithm" to algo,
                )
                mainHandler.post { result.success(payload) }
            } catch (t: Throwable) {
                Log.e("NativePdfTools", "protectPdfFile failed: ${t.message}", t)
                mainHandler.post { result.error("PDF_PROTECT_ERR", t.message ?: t.toString(), null) }
            }
        }
    }

    private fun handleMergePdfFiles(call: MethodCall, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val inputPaths = call.argument<List<String>>("inputPaths")
        val outputPath = call.argument<String>("outputPath")
        val userPassword = call.argument<String>("userPassword")

        if (inputPaths.isNullOrEmpty() || inputPaths.size < 2 || outputPath.isNullOrBlank()) {
            result.error("ARG_ERROR", "Provide at least 2 inputPaths and outputPath", null)
            return
        }

        executor.execute {
            var tempMerged: File? = null
            try {
                ensureInitialized()
                val outFile = File(outputPath)
                outFile.parentFile?.mkdirs()

                val merger = PDFMergerUtility()
                for (path in inputPaths) {
                    val f = File(path)
                    if (!f.exists()) throw IllegalArgumentException("Input PDF not found: $path")
                    merger.addSource(f)
                }

                val needsEncrypt = !userPassword.isNullOrEmpty()
                val mergeDest = if (needsEncrypt) {
                    File(outFile.parentFile, "${outFile.nameWithoutExtension}_plain.tmp.pdf").also {
                        tempMerged = it
                    }
                } else {
                    outFile
                }

                merger.destinationFileName = mergeDest.absolutePath
                merger.mergeDocuments(MemoryUsageSetting.setupTempFileOnly())

                var algo = "none"
                if (needsEncrypt) {
                    val owner = randomOwnerPassword()
                    try {
                        PDDocument.load(mergeDest, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                            protectDocument(doc, userPassword!!, owner, 256)
                            doc.save(outFile)
                            algo = "AES-256"
                        }
                    } catch (e: Throwable) {
                        Log.w("NativePdfTools", "Merge AES-256 fallback to AES-128: ${e.message}")
                        PDDocument.load(mergeDest, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                            protectDocument(doc, userPassword!!, owner, 128)
                            doc.save(outFile)
                            algo = "AES-128"
                        }
                    }
                }

                val payload = hashMapOf<String, Any>(
                    "outputPath" to outFile.absolutePath,
                    "sizeBytes" to outFile.length(),
                    "algorithm" to algo,
                )
                mainHandler.post { result.success(payload) }
            } catch (t: Throwable) {
                Log.e("NativePdfTools", "mergePdfFiles failed: ${t.message}", t)
                mainHandler.post { result.error("PDF_MERGE_ERR", t.message ?: t.toString(), null) }
            } finally {
                try {
                    tempMerged?.delete()
                } catch (_: Throwable) {}
            }
        }
    }

    private fun handleSplitPdfFile(call: MethodCall, result: MethodChannel.Result) {
        val inputPath = call.argument<String>("inputPath")
        val outputDirPath = call.argument<String>("outputDir")
        val baseName = call.argument<String>("baseName") ?: "document"
        val userPassword = call.argument<String>("userPassword")
        @Suppress("UNCHECKED_CAST")
        val selectedPagesArg = call.argument<List<Int>>("selectedPages")

        if (inputPath.isNullOrBlank() || outputDirPath.isNullOrBlank()) {
            result.error("ARG_ERROR", "Missing inputPath or outputDir", null)
            return
        }

        executor.execute {
            try {
                ensureInitialized()
                val inFile = File(inputPath)
                if (!inFile.exists()) {
                    throw IllegalArgumentException("Input PDF not found: $inputPath")
                }
                val outDir = File(outputDirPath)
                outDir.mkdirs()

                val writtenPaths = ArrayList<String>()
                val selectedSet = selectedPagesArg?.toSet()

                PDDocument.load(inFile, MemoryUsageSetting.setupTempFileOnly()).use { sourceDoc ->
                    val totalPages = sourceDoc.numberOfPages
                    if (totalPages <= 0) {
                        throw IllegalArgumentException("PDF has zero pages.")
                    }

                    val targetPages = if (selectedSet != null && selectedSet.isNotEmpty()) {
                        selectedSet.filter { it in 1..totalPages }.sorted()
                    } else {
                        (1..totalPages).toList()
                    }

                    if (targetPages.isEmpty()) {
                        throw IllegalArgumentException("No valid page numbers selected.")
                    }

                    for (pageNum in targetPages) {
                        val splitter = Splitter().apply {
                            setStartPage(pageNum)
                            setEndPage(pageNum)
                            setSplitAtPage(1)
                        }
                        val splitDocs = splitter.split(sourceDoc)
                        for (singleDoc in splitDocs) {
                            singleDoc.use { doc ->
                                val outFile = File(
                                    outDir,
                                    "${baseName}_page_${pageNum.toString().padLeftZero(3)}.pdf",
                                )
                                savePossiblyEncrypted(doc, outFile, userPassword, null)
                                writtenPaths.add(outFile.absolutePath)
                            }
                        }
                    }
                }

                val payload = hashMapOf<String, Any>(
                    "files" to writtenPaths,
                )
                mainHandler.post { result.success(payload) }
            } catch (t: Throwable) {
                Log.e("NativePdfTools", "splitPdfFile failed: ${t.message}", t)
                mainHandler.post { result.error("PDF_SPLIT_ERR", t.message ?: t.toString(), null) }
            }
        }
    }

    private fun String.padLeftZero(length: Int): String = padStart(length, '0')
}
