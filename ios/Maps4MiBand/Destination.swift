import Foundation
import Navigator
import Observation

struct Destination: Codable, Equatable, Identifiable {
    let name: String
    let address: String
    let point: Point

    var id: String { point.text }

    static func pin(_ point: Point) -> Destination {
        Destination(name: "Điểm đã chọn", address: point.text, point: point)
    }
}

@MainActor
@Observable
final class SavedDestinations {
    enum Pin: String, CaseIterable, Codable, Identifiable {
        case home, work

        var id: Self { self }
        var title: String { self == .home ? "Nhà" : "Cơ quan" }
        var icon: String { self == .home ? "house" : "briefcase" }
    }

    private struct Storage: Codable {
        var recent: [Destination] = []
        var pins: [Pin: Destination] = [:]
    }

    private static let key = "savedDestinations"
    private let defaults: UserDefaults
    private var storage: Storage

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        storage = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Storage.self, from: $0) } ?? Storage()
    }

    var recent: [Destination] { storage.recent }
    var pins: [Pin: Destination] { storage.pins }

    func remember(_ destination: Destination) {
        storage.recent = Array(([destination] + recent.filter { $0.id != destination.id }).prefix(8))
        save()
    }

    func set(_ destination: Destination?, for pin: Pin) {
        storage.pins[pin] = destination
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(storage) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
