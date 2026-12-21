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
