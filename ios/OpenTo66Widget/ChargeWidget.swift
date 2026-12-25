// "Şarj" widget'ı: küçük ve orta.

import SwiftUI
import WidgetKit

/// Başlık: "Şarjda" / "Şarjda değil". Eski veride şarj hakkında iddia yoktur.
private struct ChargeTitle: View {
    let entry: OpenTo66Entry

    var body: some View {
        if entry.data.showsCharging(at: entry.date) {
            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13, weight: .bold))
                    .accessibilityHidden(true)
                LineText(text: "Şarjda", size: 13, color: Tok.green)
            }
            .foregroundColor(Tok.green)
        } else {
            LineText(text: entry.isOld ? "Şarj" : "Şarjda değil", size: 13)
        }
    }
}

struct ChargeSmallView: View {
    let entry: OpenTo66Entry

    var body: some View {
        let d = entry.data
        if !d.hasData {
            OpenAppView(icon: "bolt.fill")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ChargeTitle(entry: entry)
                PercentText(soc: d.soc, size: 34)
                Spacer(minLength: 0)
                if d.showsCharging(at: entry.date) {
                    LineText(text: d.power ?? "—", size: 15, color: Tok.label)
                    LineText(text: "Bitiş \(d.eta ?? "—")", size: 13, color: Tok.label)
                    LineText(text: d.remaining ?? "—", size: 11)
                    SegmentedBar(soc: d.soc)
                } else {
                    LineText(text: d.energy ?? "—", size: 15, color: Tok.label)
                    LineText(text: d.rangeKm.map { "\($0) km" } ?? "—", size: 13, color: Tok.label)
                    SegmentedBar(soc: d.soc)
                    LineText(text: entry.lastDataText, size: 11)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .opacity(entry.dimming)
        }
    }
}

struct ChargeMediumView: View {
    let entry: OpenTo66Entry

    var body: some View {
        let d = entry.data
        if !d.hasData {
            OpenAppView(icon: "bolt.fill")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        ChargeTitle(entry: entry)
                        PercentText(soc: d.soc, size: 46)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        if d.showsCharging(at: entry.date) {
                            LineText(text: d.power ?? "—", size: 22, color: Tok.label)
                            LineText(text: "Bitiş \(d.eta ?? "—")", size: 15, color: Tok.label)
                            LineText(text: d.remaining ?? "—", size: 13)
                        } else {
                            LineText(text: d.rangeKm.map { "\($0) km" } ?? "—", size: 22, color: Tok.label)
                            LineText(text: "Kalan enerji \(d.energy ?? "—")", size: 14)
                        }
                    }
                }
                Spacer(minLength: 0)
                SegmentedBar(soc: d.soc, height: 10)
                if !d.showsCharging(at: entry.date) {
                    LineText(text: entry.lastDataText, size: 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .opacity(entry.dimming)
        }
    }
}

struct ChargeWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: OpenTo66Entry

    var body: some View {
        content
            .widgetURL(OpenTo66Target.charging.url)
            .widgetPanelBackground()
    }

    @ViewBuilder private var content: some View {
        if family == .systemMedium {
            ChargeMediumView(entry: entry)
        } else {
            ChargeSmallView(entry: entry)
        }
    }
}

struct OpenTo66ChargeWidget: Widget {
    let kind: String = "OpenTo66Charge"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            ChargeWidgetView(entry: entry)
        }
        .configurationDisplayName("Şarj")
        .description("Şarj gücü, bitiş saati ve kalan süre.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
