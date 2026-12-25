import SwiftUI
import OpenTo66WatchCore

/// Telefon uygulamasının koyu teması: yeşil kilitli/şarj, turuncu açık, mavi vurgu.
enum Theme {
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)
    static let orange = Color(red: 1, green: 0.624, blue: 0.039)
    static let blue = Color(red: 0.039, green: 0.518, blue: 1)
    static let climate = Color(red: 0.196, green: 0.678, blue: 0.902)
    static let red = Color(red: 1, green: 0.271, blue: 0.227)
    static let tile = Color(red: 0.133, green: 0.149, blue: 0.188)
    static let row = Color(red: 0.102, green: 0.114, blue: 0.145)
    static let track = Color(red: 0.169, green: 0.180, blue: 0.212)
    static let secondary = Color.white.opacity(0.62)
    /// Parlak zemin üstündeki yazı; güneşte beyazdan okunaklıdır.
    static let ink = Color.black.opacity(0.88)
}

/// Aracın tek satırlık durumu: renk ve simge anlamı taşır, ayrıntı yazılmaz.
struct HeadlineLabel: View {
    let headline: WatchTexts.Headline
    let size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.25) {
            if let icon { Image(icon: icon).font(.system(size: size * 0.86, weight: .bold)) }
            Text(headline.text)
                .font(.system(size: size, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(color)
        .modifier(WaitingPulse(isWaiting: headline.tone == .connecting))
    }

    private var icon: Icon? {
        switch headline.tone {
        case .locked: return .locked
        case .unlocked: return .unlocked
        case .charging, .plain, .connecting, .unavailable: return nil
        }
    }

    private var color: Color {
        switch headline.tone {
        case .locked, .charging: return Theme.green
        case .unlocked: return Theme.orange
        case .plain: return .white
        case .connecting, .unavailable: return Theme.secondary
        }
    }
}

private struct WaitingPulse: ViewModifier {
    let isWaiting: Bool

    func body(content: Content) -> some View {
        if isWaiting {
            content.phaseAnimator([1, 0.4]) { view, opacity in
                view.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.7) }
        } else {
            content
        }
    }
}

/// Basınca hafifçe küçülür; dokunuşun algılandığı hemen görülür.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
