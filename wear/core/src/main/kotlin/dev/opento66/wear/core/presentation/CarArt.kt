package dev.opento66.wear.core.presentation

/** Halkadaki araç görseli. Kimlikler telefondaki `assets/cars` adlarıyla aynıdır. */
object CarArt {
    val known: Set<String> = setOf(
        "sedan_yesil", "sedan_lacivert", "sedan_gri", "sedan_mavi",
        "sedan_siyah", "sedan_beyaz", "sedan_adacayi", "suv_kirmizi",
        "suv_yesil", "suv_lacivert", "suv_bej", "suv_gri",
        "suv_siyah", "suv_beyaz",
    )

    /** Telefon görünümü göndermediyse veya bu sürüm onu tanımıyorsa varsayılan araç. */
    fun name(look: String?): String = look?.takeIf { it in known } ?: "suv_gri"

    fun model(look: String?): String = if (name(look).startsWith("sedan")) "Sedan" else "SUV"
}
