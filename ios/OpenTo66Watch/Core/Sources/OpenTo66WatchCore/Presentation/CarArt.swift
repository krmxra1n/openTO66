/// Halkadaki araç görseli. Kimlikler telefondaki `assets/cars` adlarıyla aynıdır.
public enum CarArt {
    public static let known: Set<String> = [
        "sedan_yesil", "sedan_lacivert", "sedan_gri", "sedan_mavi",
        "sedan_siyah", "sedan_beyaz", "sedan_adacayi", "suv_kirmizi",
        "suv_yesil", "suv_lacivert", "suv_bej", "suv_gri",
        "suv_siyah", "suv_beyaz",
    ]

    /// Telefon görünümü göndermediyse veya bu sürüm onu tanımıyorsa varsayılan araç.
    public static func name(_ look: String?) -> String {
        look.flatMap { known.contains($0) ? $0 : nil } ?? "suv_gri"
    }

    public static func model(_ look: String?) -> String {
        name(look).hasPrefix("sedan") ? "Sedan" : "SUV"
    }
}
