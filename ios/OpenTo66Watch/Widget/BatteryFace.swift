import Foundation
import SwiftUI
import OpenTo66WatchCore
import WidgetKit

/// "Batarya" kadran kısayolu: pil yüzdesi ve menzil.
struct BatteryFace: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FaceKind.battery, provider: FaceTimeline()) { entry in
            BatteryFaceView(entry: entry)
        }
        .configurationDisplayName("Batarya")
        .description("Pil yüzdesi ve menzil. Dokununca uygulama açılır ve araca bağlanır.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}

/// Kadran boyuna göre görünümü seçen sarmalayıcı.
private struct BatteryFaceView: View {
    let entry: FaceEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(FaceLink.home.url)
            .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCorner: BatteryCornerFace(entry: entry)
        case .accessoryInline: BatteryInlineFace(entry: entry)
        case .accessoryRectangular: BatteryRectangularFace(entry: entry)
        default: BatteryCircularFace(entry: entry)
        }
    }
}

// MARK: - Yuvarlak

struct BatteryCircularFace: View {
    let entry: FaceEntry
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let snapshot = entry.snapshot {
            let isCharging = snapshot.showsCharging(at: entry.date)
            Gauge(value: Double(snapshot.batteryPercent), in: 0...100) {
                Text("Batarya")
            } currentValueLabel: {
                VStack(spacing: -1) {
                    Text(verbatim: "\(snapshot.batteryPercent)")
                        .font(.system(size: isCharging ? 19 : 23, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9, weight: .bold))
                    }
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(BatteryStyle.color(snapshot, at: entry.date, mode: renderingMode))
            .widgetAccentable()
            .compositingGroup() // soluk halkada uçlar üst üste görünmesin
            .opacity(BatteryStyle.opacity(snapshot, at: entry.date))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(BatteryStyle.spoken(snapshot, at: entry.date))
        } else {
            NoDataIcon()
        }
    }
}

// MARK: - Köşe

struct BatteryCornerFace: View {
    let entry: FaceEntry
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let snapshot = entry.snapshot {
            let color = BatteryStyle.color(snapshot, at: entry.date, mode: renderingMode)
            let opacity = BatteryStyle.opacity(snapshot, at: entry.date)
            VStack(spacing: -2) {
                if snapshot.showsCharging(at: entry.date) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(verbatim: "\(snapshot.batteryPercent)")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(color)
            .widgetAccentable()
            .opacity(opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(BatteryStyle.spoken(snapshot, at: entry.date))
            .widgetLabel {
                Gauge(value: Double(snapshot.batteryPercent), in: 0...100) {
                    Text("Batarya")
                }
                .tint(color)
                .opacity(opacity)
            }
        } else {
            NoDataIcon()
        }
    }
}

// MARK: - Satır

/// Satır boyunda sistem opaklığı ve rengi yok sayar; eski veri yazıyla belli edilir.
struct BatteryInlineFace: View {
    let entry: FaceEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            line(snapshot)
                .accessibilityLabel(BatteryStyle.spoken(snapshot, at: entry.date))
        } else {
            Text("Uygulamayı aç")
        }
    }

    @ViewBuilder private func line(_ snapshot: FaceSnapshot) -> some View {
        if snapshot.isStale(at: entry.date) {
            Text(verbatim: "%\(snapshot.batteryPercent) · \(BatteryStyle.lastData(snapshot))")
        } else if snapshot.showsCharging(at: entry.date) {
            Label {
                Text(verbatim: BatteryStyle.summary(snapshot))
            } icon: {
                Image(systemName: "bolt.fill")
            }
        } else {
            Text(verbatim: BatteryStyle.summary(snapshot))
        }
    }
}

// MARK: - Dikdörtgen

struct BatteryRectangularFace: View {
    let entry: FaceEntry
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let snapshot = entry.snapshot {
            let color = BatteryStyle.color(snapshot, at: entry.date, mode: renderingMode)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("openTO66")
                        .font(.system(size: 14, weight: .semibold))
                        .widgetAccentable()
                    Spacer(minLength: 0)
                    if snapshot.showsCharging(at: entry.date) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(color)
                            .widgetAccentable()
                    }
                }
                Text(verbatim: BatteryStyle.summary(snapshot))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if snapshot.isStale(at: entry.date) {
                    Text(verbatim: BatteryStyle.lastData(snapshot))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                } else {
                    Gauge(value: Double(snapshot.batteryPercent), in: 0...100) {
                        EmptyView()
                    }
                    .gaugeStyle(.accessoryLinearCapacity)
                    .tint(color)
                    .widgetAccentable()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(BatteryStyle.opacity(snapshot, at: entry.date))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(BatteryStyle.spoken(snapshot, at: entry.date))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("openTO66")
                    .font(.system(size: 14, weight: .semibold))
                    .widgetAccentable()
                Text("Uygulamayı aç")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Ortak

/// Yuvarlak ve köşe boylarında veri yokken görünen araç simgesi.
private struct NoDataIcon: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "car.fill")
                .font(.system(size: 20, weight: .semibold))
                .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("openTO66. Uygulamayı aç")
    }
}

/// Batarya görünümlerinin ortak renk ve yazıları.
private enum BatteryStyle {
    private static let blue = Color(red: 0.039, green: 0.518, blue: 1)
    private static let green = Color(red: 0.188, green: 0.820, blue: 0.345)
    private static let orange = Color(red: 1, green: 0.624, blue: 0.039)
    private static let red = Color(red: 1, green: 0.271, blue: 0.227)

    /// Renk yalnızca tam renkli kadranda anlam taşır; diğerlerinde parlaklık
    /// korunsun diye beyaz kullanılır.
    static func color(_ snapshot: FaceSnapshot, at date: Date, mode: WidgetRenderingMode) -> Color {
        guard mode == .fullColor else { return .white }
        if snapshot.showsCharging(at: date) { return green }
        if snapshot.batteryPercent <= 10 { return red }
        if snapshot.batteryPercent <= 20 { return orange }
        return blue
    }

    static func opacity(_ snapshot: FaceSnapshot, at date: Date) -> Double {
        snapshot.isStale(at: date) ? 0.5 : 1
    }

    /// "%72 · 294 km"; bilinmeyen menzil "—" olur.
    static func summary(_ snapshot: FaceSnapshot) -> String {
        "%\(snapshot.batteryPercent) · \(snapshot.range ?? "—")"
    }

    /// "Son veri 11:46"
    static func lastData(_ snapshot: FaceSnapshot) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return "Son veri \(formatter.string(from: snapshot.updatedAt))"
    }

    /// VoiceOver cümlesi.
    static func spoken(_ snapshot: FaceSnapshot, at date: Date) -> String {
        var parts = ["Batarya yüzde \(snapshot.batteryPercent)"]
        if let range = snapshot.range { parts.append("menzil \(range)") }
        if snapshot.showsCharging(at: date) { parts.append("şarjda") }
        if snapshot.isStale(at: date) { parts.append(lastData(snapshot)) }
        return parts.joined(separator: ", ")
    }
}
