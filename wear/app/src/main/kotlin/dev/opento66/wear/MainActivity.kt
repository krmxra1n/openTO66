package dev.opento66.wear

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import dev.opento66.wear.core.controller.WatchCertificateStatus
import dev.opento66.wear.core.presentation.FaceLink
import dev.opento66.wear.transport.AndroidBleTransport
import dev.opento66.wear.ui.KeyObstacle
import dev.opento66.wear.ui.ScreenActions
import dev.opento66.wear.ui.OpenTo66Screens
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * Tek ekran. Ön plan bilgisi onStart/onStop'tan gelir; bilek indiğindeki duraklama
 * (onPause) bağlantıyı ve bekleyen komutu etkilemez.
 */
class MainActivity : ComponentActivity() {
    private val permissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            runtime.refreshBluetooth()
        }
    private val prefs by lazy { getSharedPreferences("activity", MODE_PRIVATE) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Örnek oturum, araç sınıfları kurulmadan önce seçilmelidir.
        DebugHooks.readIntent(intent)
        val runtime = runtime
        runtime.start()
        // Yeniden kurulumda ve son uygulamalardan açılışta kısayol tekrarlanmaz.
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            openLink(intent)
        }

        val actions = object : ScreenActions by runtime {
            override fun resolve(action: KeyObstacle.Action) {
                if (action == KeyObstacle.Action.GrantBluetooth) grantBluetooth() else runtime.resolve(action)
            }
        }
        setContent {
            val state by runtime.screen.collectAsStateWithLifecycle()
            OpenTo66Screens(state, actions)
        }

        // İzin, anahtar ilk kez kullanılabilir olunca bir kez kendiliğinden sorulur.
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                runtime.screen.first {
                    it.watch.hasSession && it.watch.certificateStatus == WatchCertificateStatus.Available
                }
                // `DemoCar` radyo kullanmaz.
                val needed = DebugHooks.demo?.transport == null && !AndroidBleTransport.hasPermissions(this@MainActivity)
                if (needed && !prefs.getBoolean(ASKED, false)) {
                    requestBluetooth()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openLink(intent)
    }

    override fun onStart() {
        super.onStart()
        runtime.setForeground(true)
    }

    override fun onStop() {
        runtime.setForeground(false)
        super.onStop()
    }

    private fun openLink(intent: Intent) {
        if (FaceLink.parse(intent.dataString) == FaceLink.Key) runtime.openKeys()
    }

    private fun requestBluetooth() {
        prefs.edit().putBoolean(ASKED, true).apply()
        permissionLauncher.launch(AndroidBleTransport.runtimePermissions())
    }

    /** Kalıcı redde sistem pencere açmaz; kullanıcı uygulamanın ayar sayfasına gider. */
    private fun grantBluetooth() {
        val canAsk = !prefs.getBoolean(ASKED, false) ||
            AndroidBleTransport.runtimePermissions().any(::shouldShowRequestPermissionRationale)
        if (canAsk) {
            requestBluetooth()
        } else {
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)),
            )
        }
    }

    private companion object {
        const val ASKED = "bluetooth-asked.v1"
    }
}
