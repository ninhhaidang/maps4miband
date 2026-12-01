import Foundation

public struct Point: Equatable, Codable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    /// "21.0060,105.8150" as typed by the user; nil unless both numbers are valid coordinates.
    public init?(parsing text: String) {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let lon = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        self.init(lat: lat, lon: lon)
    }
}

/// A turn at route point `at`; `angle` is the turn in degrees (+ = right), nil = no arrow.
/// `street` is the street it leads onto, "" if Vietmap has no name.
public struct Maneuver: Equatable {
    public var at: Int
    public var text: String
    public var angle: Int?
    public var street: String

    public init(at: Int, text: String, angle: Int?, street: String = "") {
        self.at = at
        self.text = text
        self.angle = angle
        self.street = street
    }
}

/// One polyline for the whole trip, with maneuvers pointing at its points.
public struct Route {
    public let points: [Point]
    public let maneuvers: [Maneuver]
    public let expectedTravelTime: TimeInterval?
    /// Metres from the start to each point.
    let cum: [Double]

    public init(points: [Point], maneuvers: [Maneuver], expectedTravelTime: TimeInterval? = nil) {
        self.expectedTravelTime = expectedTravelTime
        self.points = points
        self.maneuvers = maneuvers
        var cum = [0.0]
        for (a, b) in zip(points, points.dropFirst()) { cum.append(cum.last! + dist(a, b)) }
        self.cum = cum
    }

    public var length: Double { cum.last! }
}

private let earthR = 6_371_000.0

private func rad(_ d: Double) -> Double { d * .pi / 180 }

/// Equirectangular metres (east, north) of `p` relative to `o`; exact enough over a few km.
func local(_ o: Point, _ p: Point) -> (e: Double, n: Double) {
    (rad(p.lon - o.lon) * cos(rad(o.lat)) * earthR, rad(p.lat - o.lat) * earthR)
}

/// Inverse of `local`: the point `(east, north)` metres from `o`.
func offset(_ o: Point, east: Double, north: Double) -> Point {
    let deg = 180 / Double.pi
    return Point(lat: o.lat + north / earthR * deg,
                 lon: o.lon + east / (cos(rad(o.lat)) * earthR) * deg)
}

func dist(_ a: Point, _ b: Point) -> Double {
    let (e, n) = local(a, b)
    return hypot(e, n)
}
