package dev.opento66.wear

import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import dev.opento66.wear.core.presentation.FaceLink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.regex.Pattern

/**
 * Uygulamayı saatte gerçekten açar, sayfaları gezer ve dokunuşlara yanıt
 * verdiğini denetler. Araç yerine `DemoCar` konuşur; `-e radyo true` ile gerçek
 * Bluetooth kullanılır ve karşıda sahte bir araç yayını gerekir.
 */
@RunWith(AndroidJUnit4::class)
class ScreensTest {
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val car = if (InstrumentationRegistry.getArguments().getString("radyo") == "true") "demo-radyo" else "demo"

    /** Ana ekranın halkası; açıklamasında pil yüzdesi vardır. */
    private val ring = By.desc(Pattern.compile(".*yüzde.*"))

    @Before
    fun wake() {
        device.wakeUp()
        device.executeShellCommand("svc power stayon true")
    }

    @Test
    fun carConnectsByItselfAndEveryKeyWorks() {
        open()
        dial("Kilitli", 20)
        shoot("1-ana")
        find(ring).click()
        find(By.text("Kilitli"))
        shoot("2-kilitli")

        find(By.desc("Kilidi aç")).click()
        find(By.text("Kilit açık"), 6)
        shoot("3-kilit-acik")
        pause(1_800)
        find(By.desc("Bagajı aç")).click()
        find(By.desc("Bagajı kapat"), 6)
        pause(1_800)

        // Kısa dokunuş motoru çalıştırmaz, 1 saniye basılı tutmak çalıştırır.
        val sent = By.text("Çalıştırma isteği iletildi")
        find(By.desc("Aracı çalıştır")).click()
        assertNull("Kısa dokunuş motoru çalıştırdı", look(sent, 3))
        val start = find(By.desc("Aracı çalıştır")).visibleCenter
        device.executeShellCommand("input swipe ${start.x} ${start.y} ${start.x} ${start.y} 1500")
        find(sent, 5)
        shoot("4-bagaj-acik")

        device.pressBack()
        dial("Kilit açık", 5)
    }

    /** Kadrandaki "Araç anahtarı" kısayolu düğmeleri doğrudan açar. */
    @Test
    fun faceShortcutOpensKeys() {
        open(FaceLink.Key)
        find(By.desc("Kilidi aç"), 20)
        find(By.text("Kilitli"), 20)
        find(By.desc("Kilidi aç")).click()
        find(By.text("Kilit açık"), 6)
        shoot("5-kadrandan")
    }

    @Test
    fun returnsFromBackgroundReady() {
        open()
        dial("Kilitli", 20)
        device.pressHome()
        pause(4_000)
        context.startActivity(intent())
        dial("Kilitli", 6)
    }

    @Test
    fun everyPageOpens() {
        open()
        find(ring, 20)
        up()
        find(By.text("Kilometre"))
        shoot("6-ayrintilar")
        repeat(4) { up() }
        find(By.text("Verileri sil"))
        shoot("7-ayarlar")
        repeat(7) { down() }

        find(ring)
        toLeft()
        find(By.text("bar"))
        shoot("8-lastikler")
        toRight()
        find(ring)
        toRight()
        find(By.text("21"))
        find(By.desc("Artır")).click()
        find(By.text("22"))
        shoot("9-klima")
        toLeft()
        find(ring)
        assertEquals(context.packageName, device.currentPackageName)
    }

    private fun intent(link: FaceLink? = null) = Intent(context, MainActivity::class.java)
        .setAction(Intent.ACTION_VIEW)
        .setData(link?.let { Uri.parse(it.uri) })
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        .putExtra(car, true)

    /** Örnek oturum süreç başında seçilir; testler aynı süreçte koşar, ekran yeniden açılır. */
    private fun open(link: FaceLink? = null) {
        context.startActivity(intent(link).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK))
        assertTrue("Uygulama açılmadı", device.wait(Until.hasObject(By.pkg(context.packageName).depth(0)), 15_000))
    }

    private fun find(what: BySelector, seconds: Int = 5): UiObject2 {
        val found = look(what, seconds)
        if (found == null) shoot("hata")
        assertNotNull("Ekranda yok: $what", found)
        return found!!
    }

    /** Ekran ağacının önbelleği değişen yazıyı kaçırabiliyor; her bakışta tazelenir. */
    private fun look(what: BySelector, seconds: Int): UiObject2? {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val until = SystemClock.uptimeMillis() + seconds * 1_000
        while (true) {
            automation.serviceInfo = automation.serviceInfo
            device.findObject(what)?.let { return it }
            if (SystemClock.uptimeMillis() > until) return null
            pause(100)
        }
    }

    private fun dial(text: String, seconds: Int) {
        find(By.desc(Pattern.compile("${Pattern.quote(text)}.*yüzde.*")), seconds)
    }

    private val w get() = device.displayWidth
    private val h get() = device.displayHeight
    private fun up() = swipe(w / 2, h * 3 / 4, w / 2, h / 4)
    private fun down() = swipe(w / 2, h / 4, w / 2, h * 3 / 4)
    private fun toLeft() = swipe(w * 4 / 5, h / 2, w / 5, h / 2)
    private fun toRight() = swipe(w * 3 / 10, h / 2, w * 9 / 10, h / 2)

    private fun swipe(x1: Int, y1: Int, x2: Int, y2: Int) {
        device.swipe(x1, y1, x2, y2, 12)
        pause(900)
    }

    private fun pause(ms: Long) = Thread.sleep(ms)

    private fun shoot(name: String) {
        pause(700)
        device.takeScreenshot(File(context.getExternalFilesDir(null), "$name.png"))
    }
}
