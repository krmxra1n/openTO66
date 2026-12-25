import Foundation

/// Uygulama ile widget'ının ortak alanı (App Group).
///
/// Ad sabit değildir: uygulamayı imzalayan araç kendi adını verebilir
/// (WatchBridge: `group.<uygulama kimliği>.<takım>`). İzin verilen adlar imza
/// profilinde yazar. Aynı kural Dart'ta `resolveAppGroupId()` içindedir.
///
/// iPhone widget'ı da bu dosyayı derler; yalnızca Foundation kullanır.
public enum SharedGroup {
    public static let preferred = "group.dev.opento66.shared"

    /// Bu paketin kullanabileceği ad.
    public static let identifier = choose(from: grantedGroups(in: .main))

    static func choose(from granted: [String]) -> String {
        granted.contains(preferred) ? preferred : granted.first ?? preferred
    }

    static func grantedGroups(in bundle: Bundle) -> [String] {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? Data(contentsOf: url)
        else { return [] }
        return groups(inProfile: profile)
    }

    /// Profil imzalı bir zarftır; içindeki plist düz metin olarak durur.
    static func groups(inProfile profile: Data) -> [String] {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: Data(profile[start.lowerBound..<end.upperBound]), options: [], format: nil),
              let entitlements = (plist as? [String: Any])?["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}
