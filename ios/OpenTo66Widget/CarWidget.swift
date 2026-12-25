// "Araç" widget'ı: küçük, orta, büyük ve (iOS 16+) kilit ekranı.

import SwiftUI
import WidgetKit

private func rangeText(_ d: OpenTo66Data) -> String { d.rangeKm.map { "\($0) km" } ?? "" }

/// "Son veri 11:46" ya da (şarjda) şimşek + metin.
private struct StatusRow: View {
    enum Level { case small, medium, large }

    let entry: OpenTo66Entry
    let level: Level

    private var size: CGFloat {
        switch level {
        case .small: return 11
        case .medium: return 12
        case .large: return 13
        }
    }

    private var chargingText: String {
        let data = entry.data
        let parts: [String?]
        switch level {
        case .small: parts = [data.eta]
        case .medium: parts = [data.power, data.remaining]
        case .large: parts = [data.power, data.eta, data.remaining]
        }
        let known = parts.compactMap { $0 }
        return known.isEmpty ? (data.eta ?? "Şarjda") : known.joined(separator: " · ")
    }

    var body: some View {
        if !entry.data.hasData {
            LineText(text: "Uygulamayı aç", size: size)
        } else if entry.data.showsCharging(at: entry.date) {
            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: size, weight: .bold))
                Text(chargingText)
                    .font(.system(size: size, weight: .bold))
                    .lineLimit(level == .medium ? 2 : 1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundColor(Tok.green)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Şarjda, \(chargingText)")
        } else {
            LineText(text: entry.lastDataText, size: size)
        }
    }
}

// MARK: - Ana ekran

struct CarSmallView: View {
    let entry: OpenTo66Entry
    var body: some View {
        let d = entry.data
        VStack(alignment: .leading, spacing: 2) {
            CarView(image: entry.car).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .lastTextBaseline, spacing: 1) {
                PercentText(soc: d.soc, size: 30)
                Spacer(minLength: 2)
                LineText(text: rangeText(d), size: 12)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            StatusRow(entry: entry, level: .small)
        }
        .opacity(entry.dimming)
    }
}

struct CarMediumView: View {
    let entry: OpenTo66Entry
    var body: some View {
        let d = entry.data
        HStack(spacing: 10) {
            CarView(image: entry.car).frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 1) {
                    PercentText(soc: d.soc, size: 34)
                    Spacer(minLength: 2)
                    LineText(text: rangeText(d), size: 14)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                SegmentedBar(soc: d.soc)
                StatusRow(entry: entry, level: .medium)
            }
            .frame(maxWidth: .infinity)
        }
        .opacity(entry.dimming)
    }
}

/// Büyük boydaki küçük bilgi kutusu.
private struct InfoBox: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            LineText(text: value, size: 16, color: Tok.label)
            LineText(text: title, size: 10, weight: .semibold)
        }
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(Tok.track))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value == "—" ? "bilinmiyor" : value)")
    }
}

/// Büyük boydaki kısayol düğmesi.
private struct CarShortcut: View {
    let shortcut: Shortcut

    var body: some View {
        Link(destination: shortcut.target.url) {
            VStack(spacing: 2) {
                Image(systemName: shortcut.icon)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Tok.accent)
                LineText(text: shortcut.title, size: 11, color: Tok.label)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(Tok.track))
        }
        .accessibilityLabel(shortcut.title)
    }
}

struct CarLargeView: View {
    let entry: OpenTo66Entry
    var body: some View {
        let d = entry.data
        let inside = d.inside.map { "\($0)°" } ?? "—"
        let outside = d.outside.map { "\($0)°" } ?? "—"
        let tire = d.lowestTire.map { text in d.tireUnit.map { "\(text) \($0)" } ?? text } ?? "—"
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                CarView(image: entry.car).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(alignment: .lastTextBaseline) {
                    PercentText(soc: d.soc, size: 52)
                    Spacer(minLength: 8)
                    LineText(text: d.rangeKm.map { "\($0) km" } ?? "—", size: 24)
                }
                SegmentedBar(soc: d.soc, height: 8)
                StatusRow(entry: entry, level: .large)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    InfoBox(title: "İçeride", value: inside)
                    InfoBox(title: "Dışarıda", value: outside)
                    InfoBox(title: "En düşük lastik", value: tire)
                    InfoBox(title: "Kalan enerji", value: d.energy ?? "—")
                }
            }
            .opacity(entry.dimming)
            HStack(spacing: 6) {
                CarShortcut(shortcut: .key)
                CarShortcut(shortcut: .climate)
                CarShortcut(shortcut: .charging)
                CarShortcut(shortcut: .route)
            }
        }
    }
}

// MARK: - Kilit ekranı

@available(iOS 16.0, *)
struct CarCircularView: View {
    let entry: OpenTo66Entry
    var body: some View {
        let d = entry.data
        if let soc = d.soc, d.hasData {
            Gauge(value: Double(min(max(soc, 0), 100)), in: 0...100) {
                Image(systemName: d.showsCharging(at: entry.date) ? "bolt.fill" : "car.fill")
            } currentValueLabel: {
                Text("\(soc)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .opacity(d.isStale(at: entry.date) ? 0.6 : 1)
            .accessibilityLabel("Batarya yüzde \(soc)")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "car.fill")
            }
            .accessibilityLabel("Uygulamayı aç")
        }
    }
}

struct CarRectangularView: View {
    let entry: OpenTo66Entry
    var body: some View {
        let d = entry.data
        if let soc = d.soc, d.hasData {
            let charging = d.showsCharging(at: entry.date)
            let range = d.rangeKm.map { "\($0) km" } ?? "—"
            let headline = "%\(soc) · \(range)" + (charging ? " · Şarjda" : "")
            let detail = charging ? (d.eta ?? "Şarjda") : entry.lastDataText
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(d.isStale(at: entry.date) ? 0.6 : 1)
        } else {
            Text("openTO66 · Uygulamayı aç")
                .font(.system(size: 13, weight: .semibold))
        }
    }
}

/// Kilit ekranında saatin üstündeki tek satır: "%72 · 294 km".
struct CarInlineView: View {
    let entry: OpenTo66Entry

    private var text: String {
        let d = entry.data
        guard let soc = d.soc, d.hasData else { return "Uygulamayı aç" }
        if entry.isOld { return "%\(soc) · \(entry.lastDataText)" }
        return d.rangeKm.map { "%\(soc) · \($0) km" } ?? "%\(soc)"
    }

    var body: some View {
        Label(text, systemImage: entry.data.showsCharging(at: entry.date) ? "bolt.fill" : "car.fill")
    }
}

// MARK: - Widget

/// Boya göre kök görünümü seçen en dış sarmalayıcı.
struct CarWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: OpenTo66Entry

    private var url: URL { entry.vehicleTarget.url }

    var body: some View {
        if #available(iOS 16.0, *) {
            switch family {
            case .accessoryCircular:
                CarCircularView(entry: entry).widgetURL(url).accessoryBackground()
            case .accessoryRectangular:
                CarRectangularView(entry: entry).widgetURL(url).accessoryBackground()
            case .accessoryInline:
                CarInlineView(entry: entry).widgetURL(url).accessoryBackground()
            default:
                homeScreen
            }
        } else {
            homeScreen
        }
    }

    @ViewBuilder private var homeScreen: some View {
        switch family {
        case .systemLarge:
            CarLargeView(entry: entry).widgetURL(url).widgetPanelBackground()
        case .systemMedium:
            CarMediumView(entry: entry).widgetURL(url).widgetPanelBackground()
        default:
            CarSmallView(entry: entry).widgetURL(url).widgetPanelBackground()
        }
    }
}

struct OpenTo66Widget: Widget {
    /// `lib/src/home_widget/widget_bridge.dart` içindeki kIosWidgetKind ile aynı.
    let kind: String = "OpenTo66Widget"

    private var families: [WidgetFamily] {
        var list: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
        if #available(iOS 16.0, *) {
            list += [.accessoryCircular, .accessoryRectangular, .accessoryInline]
        }
        return list
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            CarWidgetView(entry: entry)
        }
        .configurationDisplayName("Araç")
        .description("Batarya, menzil ve şarj durumu. Yalnızca gösterir; dokununca uygulamayı açar.")
        .supportedFamilies(families)
    }
}
