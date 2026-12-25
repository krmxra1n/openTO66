import SwiftUI
import OpenTo66WatchCore

/// Ana ekranın halkası: batarya çevrede, araç ve menzil içeride.
struct CarDial: View {
    let battery: Int?
    let range: String?
    let isCharging: Bool
    let headline: WatchTexts.Headline
    let car: Image
    /// Halka açılışta sıfırdan dolar.
    @State private var filled = 0.0

    init(battery: Int?, range: String?, isCharging: Bool, headline: WatchTexts.Headline, car: Image, animates: Bool = true) {
        self.battery = battery
        self.range = range
        self.isCharging = isCharging
        self.headline = headline
        self.car = car
        _filled = State(initialValue: animates ? 0 : Double(battery ?? 0) / 100)
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let k = side / 175
            ZStack {
                // Üstten alta geçiş: renk iki yanda simetriktir.
                TickRing(fraction: filled) { shades.color(at: (1 - cos($0 * 2 * .pi)) / 2) }
                Dish().padding(17 * k)
                VStack(spacing: 0) {
                    HeadlineLabel(headline: headline, size: 14 * k)
                        .frame(width: 104 * k, height: 18 * k)
                    car.resizable().scaledToFit()
                        .frame(width: 108 * k, height: 58 * k)
                    percent(k).frame(height: 33 * k)
                    Text(range ?? " ")
                        .font(.system(size: 15 * k, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(height: 17 * k)
                }
            }
            .frame(width: side, height: side)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .onAppear { fill() }
        .onChange(of: battery) { fill() }
    }

    private func percent(_ k: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 1 * k) {
            if isCharging {
                Image(icon: .charging)
                    .font(.system(size: 16 * k, weight: .bold))
                    .foregroundStyle(Theme.green)
            }
            Text(battery.map(String.init) ?? "—")
                .font(.system(size: 33 * k, weight: .bold))
                .monospacedDigit()
            Text("%")
                .font(.system(size: 16 * k, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(battery.map { "Batarya yüzde \($0)" } ?? "Batarya bilinmiyor")
    }

    private var shades: Shades {
        if isCharging { return .charging }
        return (battery ?? 100) <= 20 ? .low : .battery
    }

    private func fill() {
        withAnimation(.easeOut(duration: 0.9)) { filled = Double(battery ?? 0) / 100 }
    }
}

/// Halkanın içindeki, dokunulabilir olduğunu gösteren hafif ışıklı tabak.
struct Dish: View {
    var body: some View {
        GeometryReader { proxy in
            Circle().fill(RadialGradient(
                colors: [Color(red: 0.098, green: 0.157, blue: 0.278), Color(red: 0.020, green: 0.027, blue: 0.047)],
                center: UnitPoint(x: 0.5, y: 0.34), startRadius: 0, endRadius: proxy.size.width * 0.62
            ))
        }
    }
}

/// Oturum gelmeden önceki halka.
struct SetupDial: View {
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let k = side / 175
            ZStack {
                TickRing(fraction: 0) { _ in Theme.track }
                Dish().padding(17 * k)
                VStack(spacing: 6 * k) {
                    PhoneGlyph(height: 44 * k)
                    Text("iPhone’da\nopenTO66’yı aç")
                        .font(.system(size: 16 * k, weight: .semibold))
                        .multilineTextAlignment(.center)
                }
            }
            .frame(width: side, height: side)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }
}
