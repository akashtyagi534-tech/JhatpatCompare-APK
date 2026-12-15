package com.jhatpatcompare.jhatpat_compare

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val shareChannelName = "com.jhatpatcompare/share"
    private var shareChannel: MethodChannel? = null
    private var pendingSharedText: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        extractShareText(intent)?.let { pendingSharedText = it }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val shared = extractShareText(intent)
        if (!shared.isNullOrBlank()) {
            val ch = shareChannel
            if (ch != null) {
                ch.invokeMethod("onSharedText", shared)
            } else {
                pendingSharedText = shared
            }
        }
    }

    private fun extractShareText(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action == Intent.ACTION_SEND && intent.type?.startsWith("text/") == true) {
            val txt = intent.getStringExtra(Intent.EXTRA_TEXT)
                ?: intent.getStringExtra(Intent.EXTRA_SUBJECT)
            val cleaned = txt?.trim()
            if (!cleaned.isNullOrEmpty()) return cleaned
        }
        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val sc = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
        sc.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedText" -> {
                    val out = pendingSharedText
                    pendingSharedText = null
                    result.success(out)
                }
                else -> result.notImplemented()
            }
        }
        shareChannel = sc
    }
}
