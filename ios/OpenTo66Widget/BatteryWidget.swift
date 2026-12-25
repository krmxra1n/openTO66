// "Batarya halkası" widget'ı: saatteki çizgili halkanın sadeleştirilmiş hâli.

import SwiftUI
import WidgetKit

/// Kapsül çizgilerden oluşan tam daire; tepe noktasından saat yönünde dolar.
private struct RingTicks: View {
    let soc: Int?
    let color: Color
    let side: CGFloat
    let count = 48

    private var lit: Int {
        guard let soc = soc else { return 0 }
        let level = min(max(soc, 0), 100)
        let n = (level * count + 50) / 100
        return (level > 0 && n == 0) ? 1 : n
    }

    var body: some View {
        let length = side * 0.1
        let width = side * 0.032
        ZStack {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i < lit ? color : Tok.track)
                    .frame(width: width, height: length)
                    .offset(y: -(side - length) / 2)
                    .rotationEffect(.degrees(Double(i) * 360 / Double(count)))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct BatteryRingSmallView: View {
    let entry: OpenTo66Entry

    private var color: Color {
        if entry.data.showsCharging(at: entry.date) { return Tok.green }
        guard let soc = entry.data.soc else { return Tok.accent }
        if soc <= 10 { return Tok.red }
        if soc <= 20 { return Tok.orange }
        return Tok.accent
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RingTicks(soc: entry.data.soc, color: color, side: side)
                center(side: side)
                    .frame(width: side * 0.7)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .opacity(entry.dimming)
    }

    private func center(side: CGFloat) -> some View {
        let d = entry.data
        return VStack(spacing: 0) {
            if d.showsCharging(at: entry.date) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: side * 0.1, weight: .bold))
                    .foregroundColor(Tok.green)
                    .accessibilityLabel("Şarjda")
            }
            PercentText(soc: d.soc, size: side * 0.29)
            if !d.hasData {
                LineText(text: "Uygulamayı aç", size: side * 0.085)
            } else {
                LineText(text: d.rangeKm.map { "\($0) km" } ?? "—", size: side * 0.11)
                if d.showsCharging(at: entry.date), let eta = d.eta {
                    LineText(text: eta, size: side * 0.09, color: Tok.green)
                        .accessibilityLabel("Tahmini bitiş \(eta)")
                } else if entry.isOld {
                    LineText(text: entry.lastDataText, size: side * 0.075)
                }
            }
        }
    }
}

struct OpenTo66BatteryWidget: Widget {
    let kind: String = "OpenTo66Battery"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            BatteryRingSmallView(entry: entry)
                .widgetURL(entry.vehicleTarget.url)
                .widgetPanelBackground()
        }
        .configurationDisplayName("Batarya halkası")
        .description("Batarya yüzdesi ve menzil, büyük bir halkada.")
        .supportedFamilies([.systemSmall])
    }
}
