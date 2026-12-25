import SwiftUI
import OpenTo66WatchCore

/// Klima kadranı: telefondaki 270° yay, büyük hedef derece ve üç düğme.
struct ClimatePanel: View {
    let climate: WatchClimate?
    let hasFailed: Bool
    let inside: String?
    let outside: String?
    let target: Int
    let onTarget: (Int) -> Void
    let onPower: () -> Void

    private var isOn: Bool { climate?.isOn == true }

    var body: some View {
        GeometryReader { proxy in
            let k = min(proxy.size.width / 198, proxy.size.height / 192)
            let dial = 150 * k
            ZStack(alignment: .top) {
                TickRing(
                    fraction: Double(target - WatchClimate.targets.lowerBound + 1) / Double(WatchClimate.targets.count),
                    count: WatchClimate.targets.count * 3, start: 225, sweep: 270
                ) { Shades.temperature.color(at: $0).opacity(isOn ? 1 : 0.45) }
                .frame(width: dial, height: dial)
                .animation(.easeOut(duration: 0.2), value: target)

                VStack(spacing: 0) {
                    Text(WatchTexts.climate(climate, failed: hasFailed))
                        .font(.system(size: 14 * k, weight: .semibold))
                        .foregroundStyle(stateColor)
                        .frame(height: 18 * k)
                    HStack(alignment: .top, spacing: 0) {
                        Text("\(target)").font(.system(size: 56 * k, weight: .bold)).monospacedDigit()
                        Text("°").font(.system(size: 34 * k, weight: .semibold)).foregroundStyle(Theme.secondary)
                    }
                    .frame(height: 56 * k)
                    // Derece işareti sayıyı ortadan kaydırmasın.
                    .padding(.leading, 13 * k)
                    Text(surroundings)
                        .font(.system(size: 13 * k, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 86 * k, height: 18 * k)
                }
                .padding(.top, 29 * k)

                HStack(alignment: .bottom) {
                    step(.less, -1, "Azalt", k)
                    Spacer(minLength: 0)
                    Button(action: onPower) {
                        round(.power, 56 * k, isOn ? Theme.climate : Theme.tile, isOn ? Theme.ink : .white)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(isOn ? "Klimayı kapat" : "Klimayı aç")
                    Spacer(minLength: 0)
                    step(.more, 1, "Artır", k)
                }
                .padding(.horizontal, 9 * k)
                .frame(width: 198 * k, height: 188 * k, alignment: .bottom)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }

    private var stateColor: Color {
        if hasFailed { return Theme.orange }
        return isOn ? Theme.climate : Theme.secondary
    }

    private var surroundings: String {
        [inside.map { "İç \($0)" }, outside.map { "Dış \($0)" }].compactMap { $0 }.joined(separator: "  ")
    }

    private func step(_ icon: Icon, _ delta: Int, _ label: String, _ k: CGFloat) -> some View {
        Button { onTarget(target + delta) } label: { round(icon, 48 * k, Theme.tile, .white) }
            .buttonStyle(PressableStyle())
            // Ekranın yuvarlak köşesi düğmeyi kesmesin.
            .padding(.bottom, 13 * k)
            .disabled(!WatchClimate.targets.contains(target + delta))
            .accessibilityLabel(label)
    }

    private func round(_ icon: Icon, _ size: CGFloat, _ fill: Color, _ ink: Color) -> some View {
        Image(icon: icon)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .contentShape(Circle())
    }
}
