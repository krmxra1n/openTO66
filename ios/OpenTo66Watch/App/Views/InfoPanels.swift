import SwiftUI
import OpenTo66WatchCore

/// Dört lastik, araca üstten bakıldığındaki yerlerinde. Değerler yorumlanmaz.
struct TiresPanel: View {
    let details: VehicleDetails

    var body: some View {
        GeometryReader { proxy in
            let k = min(proxy.size.width / 198, proxy.size.height / 190)
            if details.hasTires {
                VStack(spacing: 4 * k) {
                    HStack(spacing: 4 * k) {
                        column(0, 2, k)
                        CarOutline(k: k)
                        column(1, 3, k)
                    }
                    if let unit = details.pressureUnit {
                        Text(unit).font(.system(size: 14 * k, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                Text("Lastik verisi yok")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    private func column(_ front: Int, _ rear: Int, _ k: CGFloat) -> some View {
        VStack(spacing: 14 * k) {
            ForEach([front, rear], id: \.self) { index in
                VStack(spacing: 0) {
                    Text(details.tires[index].pressure ?? "—")
                        .font(.system(size: 32 * k, weight: .bold)).monospacedDigit()
                        .fixedSize()
                    Text(details.tires[index].temperature ?? " ")
                        .font(.system(size: 14 * k, weight: .medium)).foregroundStyle(Theme.secondary)
                }
            }
        }
        .frame(width: 62 * k)
    }
}

private struct CarOutline: View {
    let k: CGFloat

    var body: some View {
        ZStack {
            VStack(spacing: 40 * k) { wheels; wheels }
            RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
                .fill(.black)
                .stroke(Color.white.opacity(0.3), lineWidth: 2 * k)
                .frame(width: 46 * k, height: 128 * k)
            RoundedRectangle(cornerRadius: 9 * k, style: .continuous)
                .fill(Theme.track)
                .frame(width: 32 * k, height: 52 * k)
        }
        .accessibilityHidden(true)
    }

    private var wheels: some View {
        HStack(spacing: 44 * k) {
            ForEach(0..<2, id: \.self) { _ in
                Capsule().fill(Color.white.opacity(0.55)).frame(width: 8 * k, height: 25 * k)
            }
        }
    }
}

struct InfoRow<Trailing: View>: View {
    let title: String
    var titleColor = Color.white.opacity(0.75)
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(titleColor).lineLimit(2)
            Spacer(minLength: 4)
            trailing.lineLimit(1)
        }
        .font(.system(size: 16, weight: .medium))
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(Theme.row, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension InfoRow where Trailing == Text {
    init(_ title: String, _ value: String, color: Color = .white) {
        self.init(title: title) { Text(value).fontWeight(.semibold).foregroundStyle(color) }
    }
}
