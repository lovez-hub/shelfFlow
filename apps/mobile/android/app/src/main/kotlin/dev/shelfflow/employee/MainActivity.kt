package dev.shelfflow.employee

import com.it_nomads.fluttersecurestorage.FlutterSecureStorageConfig
import com.it_nomads.fluttersecurestorage.NamespacedConfigSource
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(
            messenger, "dev.shelfflow.employee/secure_storage",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "commit") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val scope = call.arguments as? String
            if (scope == null || (scope.isNotEmpty() && !scope.matches(DRAFT_NAMESPACE))) {
                result.error("namespace", "Unsupported storage namespace", null)
                return@setMethodCallHandler
            }
            try {
                if (commitStorage(scope)) {
                    result.success(null)
                } else {
                    result.error("disk", "Storage commit failed", null)
                }
            } catch (_: RuntimeException) {
                result.error("disk", "Storage unavailable", null)
            }
        }
    }

    // FlutterSecureStorage 11 uses apply() for the wrapped key and the encrypted
    // values. A synchronous commit on each same preference file waits for
    // preceding asynchronous writes. Never pass answers or keys to this channel.
    private fun commitStorage(scope: String): Boolean {
        val config = FlutterSecureStorageConfig(
            mapOf(FlutterSecureStorageConfig.PREF_OPTION_STORAGE_NAMESPACE to scope)
        )
        val data = config.effectiveDataPrefsName
        return getSharedPreferences(config.effectiveKeyStoragePrefsName, MODE_PRIVATE)
            .edit().commit() &&
            NamespacedConfigSource(applicationContext, data).edit().commit() &&
            getSharedPreferences(data, MODE_PRIVATE).edit().commit()
    }

    private companion object {
        val DRAFT_NAMESPACE = Regex("shelfflow_drafts_[0-9a-f-]{36}")
    }
}
