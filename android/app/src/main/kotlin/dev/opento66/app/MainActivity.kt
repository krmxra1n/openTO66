package dev.opento66.app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Ana ekran widget'ına dokunulduğunda açılacak ekran (OpenTo66WidgetRenderer.TARGETS).
    // Yalnızca sabit bir rota anahtarıdır; VIN/konum taşımaz.
    private var widgetChannel: MethodChannel? = null
    private var pendingWidgetTarget: String? = null

    // Paylaş menüsünden gelen metin ([ShareActivity]).
    private var shareChannel: MethodChannel? = null
    private var pendingShare: String? = null
    private var placeFinder: PlaceFinder? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Sistem yeniden oluşturması (savedInstanceState != null) yeni dokunma değildir.
        if (savedInstanceState == null) {
            captureWidgetTarget(intent)
            captureShare(intent)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (captureWidgetTarget(intent)) pushWidgetTarget()
        if (captureShare(intent)) pushShare()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Güvenli anahtar (ECDSA P-256) köprüsü: MethodChannel 'smart_access_ble_package'.
        flutterEngine.plugins.add(SmartAccessKeyPlugin())
        // Widget dokunma köprüsü: soğuk açılışta Dart `consume` ile alır.
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.opento66/widget_launch",
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consume" -> {
                    result.success(pendingWidgetTarget)
                    pendingWidgetTarget = null
                }
                else -> result.notImplemented()
            }
        }
        widgetChannel = channel

        val share = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.opento66/share")
        share.setMethodCallHandler { call, result ->
            if (call.method == "consume") {
                result.success(pendingShare)
                pendingShare = null
            } else {
                result.notImplemented()
            }
        }
        shareChannel = share

        val finder = PlaceFinder(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.opento66/places")
            .setMethodCallHandler(finder)
        placeFinder = finder

        // Saat gelen kutusu: ekransız açılmış motor varsa kapanır, teslim buraya geçer.
        WatchInbox.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        placeFinder?.close()
        placeFinder = null
        WatchInbox.detach(flutterEngine.dartExecutor.binaryMessenger)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Paylaşılan metni bir kez alır; geçmişten dönüş yeni paylaşım sayılmaz. */
    private fun captureShare(intent: Intent?): Boolean {
        if (intent == null || intent.action != ShareActivity.ACTION_ROUTE) return false
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
        val text = intent.getStringExtra(ShareActivity.EXTRA_TEXT)
        intent.action = Intent.ACTION_MAIN
        intent.removeExtra(ShareActivity.EXTRA_TEXT)
        if (text.isNullOrBlank()) return false
        pendingShare = text
        return true
    }

    /** Uygulama açıkken: Dart dinleyicisi alınca bekleyen metin silinir. */
    private fun pushShare() {
        val text = pendingShare ?: return
        shareChannel?.invokeMethod(
            "open",
            text,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (pendingShare == text) pendingShare = null
                }

                override fun error(code: String, message: String?, details: Any?) {}

                override fun notImplemented() {}
            },
        )
    }

    /** Intent widget'tan geldiyse hedefi saklar; geçmişten dönüş yok sayılır. */
    private fun captureWidgetTarget(intent: Intent?): Boolean {
        if (intent == null || intent.action != OpenTo66WidgetRenderer.ACTION_OPEN) return false
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
        val target = intent.getStringExtra(OpenTo66WidgetRenderer.EXTRA_TARGET)
        if (target == null || target !in OpenTo66WidgetRenderer.TARGETS) return false
        pendingWidgetTarget = target
        // Aynı intent tekrar işlenmesin.
        intent.action = Intent.ACTION_MAIN
        return true
    }

    /** Uygulama açıkken: Dart dinleyicisine iletir; dinleyici yoksa hedef beklemede kalır. */
    private fun pushWidgetTarget() {
        val target = pendingWidgetTarget ?: return
        widgetChannel?.invokeMethod(
            "open",
            target,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (pendingWidgetTarget == target) pendingWidgetTarget = null
                }

                override fun error(code: String, message: String?, details: Any?) {}

                override fun notImplemented() {}
            },
        )
    }
}
