import Foundation

/// How the band and iPhone maps orient while riding.
public enum MapOrientation: String, CaseIterable, Equatable, Sendable {
    /// Map rotates to follow the rider's heading along the route; rider marker sits near the bottom.
    case headingUp
    /// North stays at the top; rider marker sits in the middle of the map and turns to show heading.
    case northUp

    /// Rider marker centre Y in band px for this orientation.
    public var meY: Double {
        switch self {
        case .headingUp: Tuning.headingMeY
        case .northUp: Tuning.northMeY
        }
    }
}

/// Every number to tune after a test ride, in one place.
public enum Tuning {
    /// Rider marker X in band px (horizontal centre); Y varies with `MapOrientation`. Must match `.me` in
    /// band/src/pages/index/index.ux.
    static let meX = 106.0
    static let headingMeY = 460.0
    static let northMeY = 345.0
    /// The map on the band: 212×520 px, the instruction panel covering y < 170 (MAP_TOP in band/src/common/render.js).
    static let screenW = 212.0
    static let screenH = 520.0
    static let mapTop = 170.0
    static let mapCenterY = (mapTop + screenH) / 2
    /// Minimum route heading change (degrees) before rotating the heading-up map and redrawing the grey street layer.
    static let headingThresholdDeg = 20.0
    /// Grey streets go to the band as one picture it moves rather than redraws (mapImage): the map plus this much each
    /// side, so a new one is due once the rider is this far from where the last one was made. 312×450 px, a message of
    /// up to ~12 KB in central Hà Nội against the 16 KB the band was seen to take (docs/band-screen.md).
    // shortcut: 412×550 (margin 100) would need a new picture half as often, but dense streets may take it past 16 KB;
    // widen once a bigger message is seen to arrive.
    static let layerMarginPx = 50.0
    static let metresPerPx = 2.0
    static let aheadM = 700.0
    static let behindM = 100.0
    /// How far ahead of the last segment to look when snapping; keeps a U-turn from snapping to the way back.
    static let searchM = 500.0
    /// Polyline points closer than this to the previous one are dropped.
    static let minStepPx = 3.0
    /// The band redraws 100 segments a second smoothly, 200 take 3 s (docs/band-screen.md): the route's far end goes
    /// first.
    static let maxSegments = 100
    /// At most one frame per this many seconds, unless it buzzes.
    public static let sendEvery: TimeInterval = 1
    /// Buzz once at each of these distances before a turn.
    static let buzzAtM = [200.0, 40.0]
    static let arrivedM = 20.0
    /// This far from the route for this many fixes in a row → ask for a new route.
    public static let offRouteM = 40.0
    static let offRouteFixes = 3
    /// At most one new-route request per this many seconds, failed ones included.
    static let rerouteEvery: TimeInterval = 10

    /// The values decisions in the log depend on, for the launch line.
    public static let logged: [String: Any] = [
        "offRouteM": offRouteM, "offRouteFixes": offRouteFixes, "rerouteEvery": rerouteEvery, "arrivedM": arrivedM,
        "buzzAtM": buzzAtM, "sendEvery": sendEvery, "metresPerPx": metresPerPx, "layerMarginPx": layerMarginPx,
        "headingThresholdDeg": headingThresholdDeg,
    ]
}

/// Signed angle from `from` to `to` in degrees, in (-180, 180].
func angleDelta(_ from: Double, _ to: Double) -> Double {
    var d = (to - from).truncatingRemainder(dividingBy: 360)
    if d <= -180 { d += 360 }
    if d > 180 { d -= 360 }
    return d
}

/// Rotates local `(east, north)` metres into screen-aligned `(right, up)` metres with `headingDeg` at screen top.
func rotateToScreen(east: Double, north: Double, headingDeg: Double) -> (right: Double, up: Double) {
    let h = headingDeg * .pi / 180
    let c = cos(h), s = sin(h)
    return (east * c - north * s, east * s + north * c)
}

/// Where the rider is on the route and the projected screen polyline. `seg` is the segment snapped to;
/// feed it back as the next `hint`.
/// `marks` are the turns in the drawn stretch (street-name changes and the arrival left out), flat x,y like
/// `poly`; the first of them, if any, is `turn`. `snap` is the rider on the route, drawn at `(meX, meY)`.
/// `mapHeading` is the direction (degrees clockwise from north) pointing to screen top; `heading` is the rider
/// marker's rotation in degrees clockwise from screen up.
struct Frame {
    let poly: [Int]
    let marks: [Int]
    let snap: Point
    let mapHeading: Double
    let meY: Int
    let heading: Int
    let turn: Maneuver
    let toTurn: Double
    let remaining: Double
    let offRoute: Double
    let seg: Int
}

/// Snaps `here` to the route and builds the polyline in band px according to `orientation`.
/// Only searches forward from `hint` so an out-and-back route can't snap to the return leg.
func frame(_ route: Route, here: Point, hint: Int, orientation: MapOrientation = .headingUp,
           lockedHeading: Double? = nil) -> Frame {
    let pts = route.points, cum = route.cum
    var best = hint, bestT = 0.0, bestD = Double.greatestFiniteMagnitude
    var i = hint
    while i < pts.count - 1 && cum[i] - cum[hint] <= Tuning.searchM {
        let (ax, ay) = local(here, pts[i])
        let (bx, by) = local(here, pts[i + 1])
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        let t = len2 == 0 ? 0 : min(max((-ax * dx - ay * dy) / len2, 0), 1)
        let d = hypot(ax + t * dx, ay + t * dy)
        if d < bestD { (best, bestT, bestD) = (i, t, d) }
        i += 1
    }
    let along = cum[best] + bestT * (cum[best + 1] - cum[best])
    let a = pts[best], b = pts[best + 1]
    let snap = Point(lat: a.lat + bestT * (b.lat - a.lat), lon: a.lon + bestT * (b.lon - a.lon))

    // From the route rather than GPS: GPS bearing is noise at walking speed.
    let (he, hn) = local(a, b)
    let routeHeading: Double
    if he == 0 && hn == 0 {
        routeHeading = lockedHeading ?? 0
    } else {
        let raw = (atan2(he, hn) * 180 / .pi).truncatingRemainder(dividingBy: 360)
        routeHeading = raw < 0 ? raw + 360 : raw
    }

    let mapHeading: Double
    switch orientation {
    case .northUp:
        mapHeading = 0
    case .headingUp:
        if let lockedHeading, abs(angleDelta(lockedHeading, routeHeading)) < Tuning.headingThresholdDeg {
            mapHeading = lockedHeading
        } else {
            mapHeading = routeHeading
        }
    }

    let meY = orientation.meY
    let heading = (Int(angleDelta(mapHeading, routeHeading).rounded()) + 360) % 360
    func screen(_ p: Point) -> (x: Double, y: Double) {
        let (e, n) = local(snap, p)
        let (rx, ry) = rotateToScreen(east: e, north: n, headingDeg: mapHeading)
        return (Tuning.meX + rx / Tuning.metresPerPx, meY - ry / Tuning.metresPerPx)
    }
    var poly: [Int] = []
    var last = (x: Double.nan, y: Double.nan)
    func add(_ p: Point, force: Bool = false) {
        let (x, y) = screen(p)
        if poly.count > 2 * Tuning.maxSegments || !force && hypot(x - last.x, y - last.y) < Tuning.minStepPx { return }
        poly += [Int(x.rounded()), Int(y.rounded())]
        last = (x, y)
    }
    var j = best
    while j > 0 && along - cum[j] < Tuning.behindM { j -= 1 }
    for k in j...best { add(pts[k]) }
    add(snap)
    for k in best + 1 ..< pts.count {
        let far = cum[k] - along >= Tuning.aheadM
        add(pts[k], force: far)
        if far { break }
    }

    // Skip street-name changes ("Đi thẳng", nearly every junction) so the real turn behind one shows and buzzes on time.
    func ahead(_ m: Maneuver) -> Bool { m.at > best && m.angle != 0 }
    let turn = route.maneuvers.first(where: ahead) ?? route.maneuvers.last!
    let marks = route.maneuvers
        .filter { ahead($0) && $0 != route.maneuvers.last && cum[$0.at] - along < Tuning.aheadM }
        .flatMap { m in let (x, y) = screen(pts[m.at]); return [Int(x.rounded()), Int(y.rounded())] }

    return Frame(poly: poly, marks: marks, snap: snap, mapHeading: mapHeading, meY: Int(meY), heading: heading,
                 turn: turn, toTurn: max(cum[turn.at] - along, 0), remaining: cum.last! - along, offRoute: bestD, seg: best)
}

/// The grey layer's size in band px: the map under the panel plus `Tuning.layerMarginPx` each side.
let layerW = Tuning.screenW + 2 * Tuning.layerMarginPx
let layerH = Tuning.screenH - Tuning.mapTop + 2 * Tuning.layerMarginPx

/// "80 m" under 1 km (to 10 m), else "1.6 km".
public func formatDistance(_ m: Double) -> String {
    m < 1000 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: "%.1f km", m / 1000)
}
