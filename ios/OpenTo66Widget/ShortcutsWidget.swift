// "Kısayollar" widget'ı: uygulamayı doğru sayfada açan büyük düğmeler.

import SwiftUI
import WidgetKit

/// Soldan sağa sıra: Anahtar, Klima, Şarj, Rota.
enum Shortcut {
    case key, climate, charging, route

    var title: String {
        switch self {
        case .key: return "Anahtar"
        case .climate: return "Klima"
        case .charging: return "Şarj"
        case .route: return "Rota"
        }
    }

    var icon: String {
        switch self {
        case .key: return "key.fill"
        case .climate: return "snowflake"
        case .charging: return "bolt.fill"
        case .route: return "arrow.triangle.turn.up.right.diamond.fill"
        }
    }

    var target: OpenTo66Target {
        switch self {
        case .key: return .key
        case .climate: return .climate
        case .charging: return .charging
        case .route: return .route
        }
    }
}

/// Yuvarlak simge.
private struct ShortcutCircle: View {
    let icon: String
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Tok.track)
            Image(systemName: icon)
                .font(.system(size: diameter * 0.42, weight: .bold))
                .foregroundColor(Tok.accent)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

struct ShortcutsSmallView: View {
    let entry: OpenTo66Entry

    var body: some View {
        VStack(spacing: 10) {
            ShortcutCircle(icon: Shortcut.key.icon, diameter: 76)
            LineText(text: Shortcut.key.title, size: 19, color: Tok.label)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Shortcut.key.title)
    }
}

struct ShortcutsMediumView: View {
    let entry: OpenTo66Entry

    var body: some View {
        HStack(spacing: 4) {
            button(.key)
            button(.climate)
            button(.charging)
            button(.route)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func button(_ shortcut: Shortcut) -> some View {
        Link(destination: shortcut.target.url) {
            VStack(spacing: 8) {
                ShortcutCircle(icon: shortcut.icon, diameter: 58)
                LineText(text: shortcut.title, size: 14, color: Tok.label)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(shortcut.title)
    }
}

struct ShortcutsWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: OpenTo66Entry

    var body: some View {
        content
            .widgetURL(OpenTo66Target.key.url)
            .widgetPanelBackground()
    }

    @ViewBuilder private var content: some View {
        if family == .systemMedium {
            ShortcutsMediumView(entry: entry)
        } else {
            ShortcutsSmallView(entry: entry)
        }
    }
}

struct OpenTo66ShortcutsWidget: Widget {
    let kind: String = "OpenTo66Shortcuts"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            ShortcutsWidgetView(entry: entry)
        }
        .configurationDisplayName("Kısayollar")
        .description("Anahtar, Klima, Şarj ve Rota sayfalarını tek dokunuşla açar.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
