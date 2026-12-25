import SwiftUI
import OpenTo66WatchCore

/// Araç anahtarı: dört büyük düğme. Renkli düğme aracın şu anki durumudur
/// (telefondaki gibi yeşil kilitli, turuncu açık, mavi bagaj açık).
struct KeyPad: View {
    let headline: WatchTexts.Headline
    var isLocked: Bool?
    var isTrunkOpen = false
    /// Sonucu beklenen ve az önce tamamlanan komut.
    var running: CarCommand?
    var done: CarCommand?
    let onCommand: (CarCommand) -> Void

    var body: some View {
        GeometryReader { proxy in
            let k = proxy.size.width / 198
            let gap = 5 * k
            let label = 17 * k
            let tiles = max(0, proxy.size.height - label - 2 * gap)
            VStack(spacing: gap) {
                HeadlineLabel(headline: headline, size: 14 * k)
                    .frame(maxWidth: .infinity).frame(height: label)
                HStack(spacing: gap) {
                    tap(.doorOpen, .unlocked, "Kilidi aç", isLocked == false ? Theme.orange : nil, k)
                    tap(.doorClose, .locked, "Kilitle", isLocked == true ? Theme.green : nil, k)
                }
                .frame(height: tiles * 0.57)
                HStack(spacing: gap) {
                    if isTrunkOpen {
                        tap(.trunkClose, .trunkClose, "Bagajı kapat", Theme.blue, k, corner: .bottomLeading)
                    } else {
                        tap(.trunkOpen, .trunkOpen, "Bagajı aç", nil, k, corner: .bottomLeading)
                    }
                    HoldTile(isRunning: running == .carStart, isDone: done == .carStart, scale: k) {
                        onCommand(.carStart)
                    }
                    .disabled(running != nil)
                }
                .frame(height: tiles * 0.43)
            }
        }
    }

    private func tap(
        _ command: CarCommand, _ icon: Icon, _ title: String, _ tint: Color?, _ k: CGFloat,
        corner: Alignment? = nil
    ) -> some View {
        Button { onCommand(command) } label: {
            KeyTile(
                icon: icon, title: title, tint: tint,
                isRunning: running == command, isDone: done == command, screenCorner: corner, scale: k
            )
        }
        .buttonStyle(PressableStyle())
        .disabled(running != nil)
    }
}

private struct KeyTile: View {
    let icon: Icon
    let title: String
    var tint: Color?
    var isRunning = false
    var isDone = false
    /// Alt sıradaki küçük düğmenin ekranın köşesine bakan yanı.
    var screenCorner: Alignment?
    let scale: CGFloat

    var body: some View {
        let isSmall = screenCorner != nil
        let size = (isSmall ? 25 : 36) * scale
        VStack(spacing: (isSmall ? 4 : 6) * scale) {
            Group {
                if isRunning {
                    ProgressView().tint(foreground)
                } else {
                    Image(icon: isDone ? .done : icon)
                        .font(.system(size: size, weight: .semibold))
                }
            }
            .frame(height: size * 1.15)
            Text(title)
                .font(.system(size: (isSmall ? 14 : 16) * scale, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        // Alt sırada yazı, ekranın yuvarlak köşesinden içeride kalır.
        .padding(.horizontal, (isSmall ? 10 : 4) * scale)
        .padding(.bottom, isSmall ? 3 * scale : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(foreground)
        .background(tint ?? Theme.tile, in: shape)
        .contentShape(shape)
    }

    private var foreground: Color { tint == nil || tint == Theme.blue ? .white : Theme.ink }
    private var shape: UnevenRoundedRectangle { .keyTile(screenCorner, scale) }
}

private extension UnevenRoundedRectangle {
    /// Alttaki dış köşe ekranın yuvarlaklığını izler, kesik görünmez.
    static func keyTile(_ corner: Alignment?, _ scale: CGFloat) -> UnevenRoundedRectangle {
        let radius = 27 * scale, outer = 44 * scale
        return UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: corner == .bottomLeading ? outer : radius,
            bottomTrailingRadius: corner == .bottomTrailing ? outer : radius, topTrailingRadius: radius,
            style: .continuous
        )
    }
}

/// "Çalıştır" telefondaki gibi 1 saniye basılı tutunca gider; yanlışlıkla dokunmak yetmez.
private struct HoldTile: View {
    let isRunning: Bool
    let isDone: Bool
    let scale: CGFloat
    let onHeld: () -> Void
    @State private var isPressing = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        KeyTile(
            icon: .power, title: isPressing ? "Basılı tut" : "Çalıştır",
            isRunning: isRunning, isDone: isDone, screenCorner: .bottomTrailing, scale: scale
        )
        .overlay {
            UnevenRoundedRectangle.keyTile(.bottomTrailing, scale)
                .trim(from: 0, to: isPressing ? 1 : 0)
                .stroke(Theme.green, style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
                .padding(2.5 * scale)
                .animation(isPressing ? .linear(duration: 1) : .easeOut(duration: 0.2), value: isPressing)
        }
        .onLongPressGesture(minimumDuration: 1, maximumDistance: 60) {
            isPressing = false
            if isEnabled { onHeld() }
        } onPressingChanged: { pressing in
            isPressing = pressing && isEnabled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Aracı çalıştır")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if isEnabled { onHeld() } }
    }
}

/// Anahtar kullanılamıyorsa düğmelerin yerine tek cümle ve varsa tek eylem.
struct KeyNotice: View {
    /// `nil` ise telefon çizilir.
    let icon: Icon?
    let text: String
    var detail: String?
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            if let icon {
                Image(icon: icon).font(.system(size: 34, weight: .medium)).foregroundStyle(Theme.blue)
            } else {
                PhoneGlyph(height: 40)
            }
            Text(text).font(.system(size: 17, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            if let actionTitle {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Theme.blue, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 2)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
