import SwiftUI

/// Kullanılan SF Symbols. watchOS'ta her simge yoktur (ör. `iphone`); hepsinin
/// bulunduğunu `AppTests` denetler.
enum Icon: String, CaseIterable {
    case locked = "lock.fill"
    case unlocked = "lock.open.fill"
    case trunkOpen = "arrow.up.to.line"
    case trunkClose = "arrow.down.to.line"
    case power
    case done = "checkmark"
    case charging = "bolt.fill"
    case less = "minus"
    case more = "plus"
    case refresh = "arrow.triangle.2.circlepath"
    case permission = "hand.raised.fill"
    case warning = "exclamationmark.triangle.fill"
}

extension Image {
    init(icon: Icon) { self.init(systemName: icon.rawValue) }
}

/// Telefon çizimi; `iphone` simgesi watchOS 11'de bulunmuyor.
struct PhoneGlyph: View {
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: height * 0.16, style: .continuous)
            .stroke(Theme.blue, lineWidth: height * 0.085)
            .overlay(alignment: .bottom) {
                Capsule().fill(Theme.blue)
                    .frame(width: height * 0.2, height: height * 0.06)
                    .padding(.bottom, height * 0.12)
            }
            .frame(width: height * 0.54, height: height)
            .accessibilityHidden(true)
    }
}
