package dev.opento66.app

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import kotlin.math.cos
import kotlin.math.sin

/**
 * Batarya halkası: 60 kısa çizgi. Bitmap'ler beyaz maskedir; renk yerleşimdeki
 * `android:tint` ile verilir, böylece açık/koyu tema değişince de doğru kalır.
 */
internal object OpenTo66WidgetRing {
    private const val SIZE = 320
    private const val TICKS = 60

    /** Yüzdeye karşılık gelen dolu çizgi sayısı. */
    fun filledTicks(soc: Int?): Int {
        val level = soc?.coerceIn(0, 100) ?: return 0
        val n = (level * TICKS + 50) / 100
        return if (level > 0 && n == 0) 1 else n
    }

    /** [from] (dahil) ile [to] (hariç) arasındaki çizgiler; 0 saat 12 yönüdür. */
    fun draw(from: Int, to: Int): Bitmap {
        val bmp = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            strokeWidth = SIZE * 0.022f
            strokeCap = Paint.Cap.ROUND
        }
        val c = SIZE / 2f
        val outer = c - paint.strokeWidth
        val inner = outer - SIZE * 0.085f
        for (i in from until to) {
            val a = Math.toRadians(i * 360.0 / TICKS - 90.0)
            val x = cos(a).toFloat()
            val y = sin(a).toFloat()
            canvas.drawLine(c + x * inner, c + y * inner, c + x * outer, c + y * outer, paint)
        }
        return bmp
    }

    const val COUNT = TICKS
}
