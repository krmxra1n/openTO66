package dev.opento66.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Paylaş menüsündeki hedef. Harita uygulamasından gelen metni tek açık
 * [MainActivity]'ye iletir ve hemen kapanır; böylece harita uygulamasının
 * içinde ikinci bir uygulama ekranı açılmaz.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val fromHistory = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim()
        if (savedInstanceState == null && !fromHistory &&
            intent.action == Intent.ACTION_SEND && !text.isNullOrEmpty()
        ) {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(ACTION_ROUTE)
                    .putExtra(EXTRA_TEXT, text.take(MAX_LENGTH))
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    ),
            )
        }
        finish()
    }

    companion object {
        const val ACTION_ROUTE = "dev.opento66.app.action.SHARE_ROUTE"
        const val EXTRA_TEXT = "text"
        private const val MAX_LENGTH = 4000
    }
}
