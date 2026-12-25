import Foundation
import SwiftUI
import OpenTo66WatchCore
import WidgetKit

/// Kadranın belli bir anda göstereceği bilgi.
struct FaceEntry: TimelineEntry {
    let date: Date
    /// `nil`: hiç veri yok (ya da ortak alan verilmedi).
    let snapshot: FaceSnapshot?

    /// Galeri önizlemesi ve yer tutucu için örnek veri.
    static func sample(at date: Date = Date()) -> FaceEntry {
        FaceEntry(
            date: date,
            snapshot: FaceSnapshot(batteryPercent: 72, range: "294 km", isCharging: false, updatedAt: date)
        )
    }
}

/// Uygulama yeni veri yazınca kadranı kendisi yeniletir; bu yüzden ilke `.never`.
struct FaceTimeline: TimelineProvider {
    func placeholder(in context: Context) -> FaceEntry {
        .sample()
    }

    func getSnapshot(in context: Context, completion: @escaping (FaceEntry) -> Void) {
        if context.isPreview {
            completion(.sample())
        } else {
            completion(FaceEntry(date: Date(), snapshot: FaceStore().load()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FaceEntry>) -> Void) {
        let now = Date()
        let snapshot = FaceStore().load()
        var entries = [FaceEntry(date: now, snapshot: snapshot)]
        if let snapshot {
            // `isStale` sürenin aşılmasını ister; bu yüzden bir saniye sonrası.
            let staleDate = snapshot.updatedAt.addingTimeInterval(FaceSnapshot.staleAfter + 1)
            if staleDate > now {
                entries.append(FaceEntry(date: staleDate, snapshot: snapshot))
            }
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}
