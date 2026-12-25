// "Klima" widget'ı: iç ve dış sıcaklık. Komut göndermez; klima sayfasını açar.

import SwiftUI
import WidgetKit

struct ClimateSmallView: View {
    let entry: OpenTo66Entry

    var body: some View {
        let d = entry.data
        let inside = d.inside.map { "\($0)°" } ?? "—"
        let outside = d.outside.map { "\($0)°" } ?? "—"
        VStack(spacing: 2) {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "snowflake")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Tok.accent)
                        .accessibilityHidden(true)
                    LineText(text: entry.isOld ? entry.lastDataText : "İçeride", size: 12)
                }
                Spacer(minLength: 0)
                Text(inside)
                    .font(.system(size: 48, weight: .bold))
                    .foregroundColor(Tok.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(d.inside.map { "İçeride \($0) derece" } ?? "İç sıcaklık bilinmiyor")
                LineText(text: d.hasSnapshot ? "Dışarıda \(outside)" : "Uygulamayı aç", size: 13)
            }
            .opacity(entry.dimming)
            Spacer(minLength: 0)
            LineText(text: "Ayarla", size: 13, color: Tok.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(Capsule().fill(Tok.track))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct OpenTo66ClimateWidget: Widget {
    let kind: String = "OpenTo66Climate"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            ClimateSmallView(entry: entry)
                .widgetURL(OpenTo66Target.climate.url)
                .widgetPanelBackground()
        }
        .configurationDisplayName("Klima")
        .description("İç ve dış sıcaklık. Dokununca klima sayfası açılır.")
        .supportedFamilies([.systemSmall])
    }
}
