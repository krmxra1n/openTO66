// Ortak renkler, arka plan ve küçük bileşenler (açık/koyu).

import SwiftUI
import WidgetKit

private func adaptiveColor(_ light: UInt32, lightAlpha: Double = 1, _ dark: UInt32, darkAlpha: Double = 1) -> Color {
    Color(
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            let a = isDark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: CGFloat(a))
        })
}

enum Tok {
    static let label = adaptiveColor(0x000000, 0xFFFFFF)
    static let label2 = adaptiveColor(0x3C3C43, lightAlpha: 0.62, 0xEBEBF5, darkAlpha: 0.62)
    static let track = adaptiveColor(0x767680, lightAlpha: 0.16, 0x767680, darkAlpha: 0.28)
    static let accent = adaptiveColor(0x007AFF, 0x0A84FF)
    static let green = adaptiveColor(0x34C759, 0x30D158)
    static let orange = adaptiveColor(0xFF9500, 0xFF9F0A)
    static let red = adaptiveColor(0xFF3B30, 0xFF453A)
    static let bgTop = adaptiveColor(0xF6F8FB, 0x0B111C)
    static let bgBottom = adaptiveColor(0xE8ECF2, 0x04060B)

    static let background = LinearGradient(
        colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom)
}

extension View {
    /// iOS 17+ `containerBackground` zorunlu (kenar boşluğunu sistem ekler);
    /// iOS 15/16'da boşluk ve arka plan elle verilir.
    @ViewBuilder func widgetPanelBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.frame(maxWidth: .infinity, maxHeight: .infinity)
                .containerBackground(for: .widget) { Tok.background }
        } else {
            self.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
                .background(Tok.background)
        }
    }

    /// Kilit ekranı aileleri: iOS 17+ için saydam kapsayıcı arka planı.
    @ViewBuilder func accessoryBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(for: .widget) { Color.clear }
        } else {
            self
        }
    }
}

// MARK: - Bileşenler

struct CarView: View {
    let image: UIImage?
    var body: some View {
        if let image = image {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            Color.clear
        }
    }
}

/// 24 parçalı batarya çubuğu (dolu: yeşil, ≤%20 turuncu, ≤%10 kırmızı).
struct SegmentedBar: View {
    let soc: Int?
    var height: CGFloat = 6
    let segments = 24

    private var filled: Int {
        guard let soc = soc else { return 0 }
        let level = min(max(soc, 0), 100)
        let n = (level * segments + 50) / 100
        return (level > 0 && n == 0) ? 1 : n
    }

    private var onColor: Color {
        guard let soc = soc else { return Tok.track }
        if soc <= 10 { return Tok.red }
        if soc <= 20 { return Tok.orange }
        return Tok.green
    }

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(0..<segments, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < filled ? onColor : Tok.track)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Büyük yüzde yazısı: "%72". Bilinmiyorsa "—".
struct PercentText: View {
    let soc: Int?
    let size: CGFloat

    private var number: String { soc.map { "\($0)" } ?? "—" }

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 1) {
            if soc != nil {
                Text(verbatim: "%")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundColor(Tok.label2)
            }
            Text(number)
                .font(.system(size: size, weight: .bold).monospacedDigit())
                .foregroundColor(Tok.label)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(soc.map { "Batarya yüzde \($0)" } ?? "Batarya bilinmiyor")
    }
}

/// Tek satırlık, taşınca küçülen kalın yazı.
struct LineText: View {
    let text: String
    let size: CGFloat
    var color: Color = Tok.label2
    var weight: Font.Weight = .bold

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundColor(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// Hiç veri yokken gösterilen ortak görünüm.
struct OpenAppView: View {
    let icon: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .semibold))
                .foregroundColor(Tok.label2)
                .accessibilityHidden(true)
            LineText(text: "Uygulamayı aç", size: 15, color: Tok.label)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
