package com.gixbeesolution

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

class ResumeFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private var preview: File? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gixbee/photography")
            .setMethodCallHandler { call, result ->
                if (call.method != "shareOffer") {
                    result.notImplemented()
                } else {
                    val bytes = call.arguments as? ByteArray
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("invalid", "Missing offer PDF", null)
                    } else {
                        shareOffer(bytes, result)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gixbee/resume")
            .setMethodCallHandler { call, result ->
                if (call.method != "preview") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val extension = call.argument<String>("extension")
                val bytes = call.argument<ByteArray>("bytes")
                if (extension !in setOf("pdf", "doc", "docx") || bytes == null) {
                    result.error("invalid", "Unsupported document", null)
                    return@setMethodCallHandler
                }
                thread {
                    val folder = File(cacheDir, "resume-preview")
                    var file: File? = null
                    try {
                        folder.mkdirs()
                        val document = File.createTempFile("resume-", ".$extension", folder)
                        file = document
                        document.writeBytes(bytes)
                        runOnUiThread { openResume(document, result) }
                    } catch (_: IOException) {
                        file?.delete()
                        result.error("unavailable", "Could not prepare document", null)
                    }
                }
            }
    }

    private fun shareOffer(bytes: ByteArray, result: MethodChannel.Result) {
        thread {
            val folder = File(cacheDir, "photography-offers")
            var pending: File? = null
            try {
                folder.mkdirs()
                // A receiving app can read the PDF after the chooser closes.
                val cutoff = System.currentTimeMillis() - 86_400_000L
                folder.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
                val file = File.createTempFile("Gixbee-offer-", ".pdf", folder)
                pending = file
                file.writeBytes(bytes)
                val uri = FileProvider.getUriForFile(this, "$packageName.resume", file)
                runOnUiThread {
                    try {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "application/pdf"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(intent, "Share PDF"))
                        result.success(null)
                    } catch (_: RuntimeException) {
                        file.delete()
                        result.error("unavailable", "Could not open sharing", null)
                    }
                }
            } catch (_: Exception) {
                pending?.delete()
                result.error("unavailable", "Could not prepare offer", null)
            }
        }
    }

    private fun openResume(file: File, result: MethodChannel.Result) {
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.resume", file)
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, contentResolver.getType(uri))
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(intent)
            preview = file
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            file.delete()
            result.success(false)
        } catch (_: SecurityException) {
            file.delete()
            result.error("unavailable", "Could not open document", null)
        }
    }

    override fun onResume() {
        super.onResume()
        preview?.delete()
        preview = null
    }
}
