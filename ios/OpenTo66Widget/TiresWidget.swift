// "Lastikler" widget'ı: dört köşede basınç. Eşik ya da uyarı yoktur.

import SwiftUI
import WidgetKit

/// Üstten sade araç çizimi; ön taraf yukarıdadır.
private struct CarOutline: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: w * 0.07)
                        .fill(Tok.label2)
                        .frame(width: w * 0.2, height: h * 0.19)
                        .position(x: i % 2 == 0 ? w * 0.1 : w * 0.9, y: i < 2 ? h * 0.23 : h * 0.77)
                }
                RoundedRectangle(cornerRadius: w * 0.3)
                    .fill(Tok.bgTop)
                    .frame(width: w * 0.74, height: h)
                RoundedRectangle(cornerRadius: w * 0.3)
                    .strokeBorder(Tok.label2, lineWidth: 2)
                    .frame(width: w * 0.74, height: h)
                RoundedRectangle(cornerRadius: w * 0.1)
                    .fill(Tok.track)
                    .frame(width: w * 0.52, height: h * 0.16)
                    .position(x: w / 2, y: h * 0.32)
                RoundedRectangle(cornerRadius: w * 0.08)
                    .fill(Tok.track)
                    .frame(width: w * 0.5, height: h * 0.11)
                    .position(x: w / 2, y: h * 0.75)
            }
            .frame(width: w, height: h)
        }
        .aspectRatio(0.54, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Tek lastiğin değeri; orta boyda konum adıyla birlikte.
private struct TireValue: View {
    let name: String
    let value: String?
    let unit: String?
    let showsName: Bool
    let alignment: HorizontalAlignment

    private var spoken: String {
        guard let value = value else { return "\(name) lastik bilinmiyor" }
        return "\(name) lastik \(value) \(unit ?? "")"
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            if showsName {
                LineText(text: name, size: 12, weight: .semibold)
            }
            LineText(text: value ?? "—", size: showsName ? 28 : 22, color: Tok.label)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// İki boyun ortak yerleşimi.
private struct TireLayout: View {
    let entry: OpenTo66Entry
    let showsName: Bool

    private var footer: String {
        let d = entry.data
        if !d.hasSnapshot { return "Uygulamayı aç" }
        let unit = d.tireUnit ?? "—"
        // Küçük boyda saat yalnızca veri eskiyse yazılır.
        return (showsName || entry.isOld) ? "\(entry.lastDataText) · \(unit)" : unit
    }

    var body: some View {
        let d = entry.data
        VStack(spacing: 4) {
            HStack(spacing: showsName ? 18 : 6) {
                VStack(alignment: .trailing, spacing: 0) {
                    value("Sol ön", d.tireFrontLeft, .trailing)
                    Spacer(minLength: 0)
                    value("Sol arka", d.tireRearLeft, .trailing)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .trailing)
                CarOutline()
                VStack(alignment: .leading, spacing: 0) {
                    value("Sağ ön", d.tireFrontRight, .leading)
                    Spacer(minLength: 0)
                    value("Sağ arka", d.tireRearRight, .leading)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            LineText(text: footer, size: 11)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(entry.dimming)
    }

    private func value(_ name: String, _ text: String?, _ alignment: HorizontalAlignment) -> TireValue {
        TireValue(name: name, value: text, unit: entry.data.tireUnit, showsName: showsName, alignment: alignment)
    }
}

struct TiresSmallView: View {
    let entry: OpenTo66Entry
    var body: some View {
        TireLayout(entry: entry, showsName: false)
    }
}

struct TiresMediumView: View {
    let entry: OpenTo66Entry
    var body: some View {
        TireLayout(entry: entry, showsName: true)
    }
}

struct TiresWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: OpenTo66Entry

    var body: some View {
        content
            .widgetURL(OpenTo66Target.vehicle.url)
            .widgetPanelBackground()
    }

    @ViewBuilder private var content: some View {
        if family == .systemMedium {
            TiresMediumView(entry: entry)
        } else {
            TiresSmallView(entry: entry)
        }
    }
}

struct OpenTo66TiresWidget: Widget {
    let kind: String = "OpenTo66Tires"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            TiresWidgetView(entry: entry)
        }
        .configurationDisplayName("Lastikler")
        .description("Dört lastiğin basıncı.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
