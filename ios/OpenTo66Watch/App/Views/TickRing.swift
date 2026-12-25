import SwiftUI

/// Kapsül çizgilerden oluşan gösterge. Batarya tam daire, klima 270° yaydır.
struct TickRing: View, Animatable {
    /// 0...1
    var fraction: Double
    var count = 60
    /// Derece; 0 tepe noktasıdır ve saat yönünde artar.
    var start = 0.0
    var sweep = 360.0
    /// Çizginin yay üzerindeki yerine (0...1) göre rengi.
    let shade: (Double) -> Color

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let length = size.width * 0.069
            let width = size.width * 0.0257
            let radius = (size.width - length) / 2
            let steps = Double(sweep < 360 ? count - 1 : count)
            let lit = Int((fraction * Double(count)).rounded())
            for index in 0..<count {
                let position = Double(index) / steps
                let angle = Angle.degrees(start + sweep * position)
                var tick = context
                tick.translateBy(
                    x: size.width / 2 + sin(angle.radians) * radius,
                    y: size.height / 2 - cos(angle.radians) * radius
                )
                tick.rotate(by: angle)
                tick.fill(
                    Path(
                        roundedRect: CGRect(x: -width / 2, y: -length / 2, width: width, height: length),
                        cornerRadius: width / 2
                    ),
                    with: .color(index < lit ? shade(position) : Theme.track)
                )
            }
        }
        .accessibilityHidden(true)
    }
}

/// Renk geçişi; `Color.mix` watchOS 11 ister.
struct Shades {
    private let stops: [SIMD3<Double>]

    init(_ stops: SIMD3<Double>...) { self.stops = stops }

    func color(at position: Double) -> Color {
        let scaled = min(1, max(0, position)) * Double(stops.count - 1)
        let index = min(stops.count - 2, Int(scaled))
        let c = stops[index] + (stops[index + 1] - stops[index]) * (scaled - Double(index))
        return Color(red: c.x, green: c.y, blue: c.z)
    }

    static let battery = Shades([0.039, 0.518, 1], [0.294, 0.839, 0.961])
    static let charging = Shades([0.122, 0.655, 0.271], [0.357, 0.898, 0.518])
    static let low = Shades([1, 0.624, 0.039], [1, 0.271, 0.227])
    static let temperature = Shades([0.353, 0.784, 0.980], [0.188, 0.820, 0.345], [1, 0.624, 0.039])
}
