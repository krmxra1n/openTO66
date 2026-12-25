import Foundation
import SwiftUI
import OpenTo66WatchCore
import WidgetKit

/// "Araç anahtarı" kadran kısayolu. Veri göstermez, yalnızca düğmeleri açar.
struct KeyFace: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FaceKind.key, provider: KeyTimeline()) { entry in
            KeyFaceView(entry: entry)
        }
        .configurationDisplayName("Araç anahtarı")
        .description("Tek dokunuşla kilit, bagaj ve çalıştırma düğmeleri.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

/// Değişmeyen tek giriş; ortak alan okunmaz.
private struct KeyTimeline: TimelineProvider {
    func placeholder(in context: Context) -> FaceEntry {
        FaceEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (FaceEntry) -> Void) {
        completion(FaceEntry(date: Date(), snapshot: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FaceEntry>) -> Void) {
        completion(Timeline(entries: [FaceEntry(date: Date(), snapshot: nil)], policy: .never))
    }
}

/// Kadran boyuna göre görünümü seçen sarmalayıcı.
private struct KeyFaceView: View {
    let entry: FaceEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(FaceLink.key.url)
            .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCorner: KeyCornerFace(entry: entry)
        default: KeyCircularFace(entry: entry)
        }
    }
}

struct KeyCircularFace: View {
    let entry: FaceEntry

    var body: some View {
        KeyIcon(size: 24)
    }
}

struct KeyCornerFace: View {
    let entry: FaceEntry

    var body: some View {
        KeyIcon(size: 20)
            .widgetLabel("Anahtar")
    }
}

private struct KeyIcon: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "key.fill")
                .font(.system(size: size, weight: .bold))
                .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Araç anahtarı")
    }
}
