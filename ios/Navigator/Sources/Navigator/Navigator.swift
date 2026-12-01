import Foundation

/// One message to the quick app (band/src/pages/index/index.ux): p = polyline in band px (rider at 106, y),
/// t = turn marks on it (flat x,y), s = a new layer of grey streets (base64 PNG, layerW×layerH),
/// o = where the layer's top-left goes on the screen (x,y; nil = no layer), n = street of the first mark,
/// y = rider marker centre Y in band px (460 heading-up, 345 north-up), h = the rider's heading (degrees clockwise
/// from screen up), a = turn angle (+ right, nil = no arrow), d = distance to the turn, i = instruction,
/// r = remaining, v = 1 to buzz.
/// A message with only `i` is a status message.
public struct BandMessage: Encodable, Equatable {
    public var p: [Int]?
    public var t: [Int]?
    public var s: String?
    public var o: [Int]?
    public var n: String?
    public var y: Int?
    public var h: Int?
    public var a: Int?
    public var d: String?
    public var i: String
    public var r: String?
    public var v: Int?

    public init(p: [Int]? = nil, t: [Int]? = nil, s: String? = nil, o: [Int]? = nil, n: String? = nil, y: Int? = nil,
                h: Int? = nil, a: Int? = nil, d: String? = nil, i: String, r: String? = nil, v: Int? = nil) {
        (self.p, self.t, self.s, self.o, self.n, self.y, self.h, self.a, self.d, self.i, self.r, self.v) =
            (p, t, s, o, n, y, h, a, d, i, r, v)
    }

    /// Keys sorted so the same screen is always the same bytes, in the log too. Slashes as they are: escaped, the
    /// grey-street picture's base64 grows by one byte in 64.
    public var json: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try! encoder.encode(self)
    }
}

/// Follows timed GPS fixes along a route and decides what the band shows and when.
public final class Navigator {
    public enum Effect: Equatable {
        case send(BandMessage)
        /// Last message; navigation is over.
        case arrived(BandMessage)
        /// Off the route: fetch a new one from here, then call `rerouted` or `rerouteFailed`.
        case reroute(from: Point)
    }

    /// What the last `update` decided and the numbers it went by, for the log.
    public struct Trace: Equatable {
        /// arrived, reroute, rerouting (a new route is on its way), rerouteWait (asked too recently), throttled, send.
        public var why = ""
        public var offM = 0.0, toTurnM = 0.0, remainM = 0.0
        public var offFixes = 0
        public var buzz = false
        public var fields: [String: Any] {
            ["why": why, "offM": offM, "toTurnM": toTurnM, "remainM": remainM, "offFixes": offFixes, "buzz": buzz]
        }
    }
    public private(set) var trace = Trace()

    private var route: Route
    public var orientation: MapOrientation {
        didSet {
            guard orientation != oldValue else { return }
            anchor = nil
            layerHeading = nil
            lockedHeading = nil
            lastSend = nil
        }
    }
    /// Streets around the route (StreetMap), drawn grey once they are in; none until then.
    public var streets: [[Point]] = [] {
        didSet {
            anchor = nil
            layerHeading = nil
        }
    }
    /// Middle of the grey layer the band has; nil = send a new one.
    private var anchor: Point?
    /// Heading (degrees clockwise from north) the current grey layer PNG was rendered at.
    private var layerHeading: Double?
    /// Locked map heading (degrees clockwise from north) in `headingUp` mode.
    private var lockedHeading: Double?
    private var seg = 0
    private var lastSend: Date?
    private var done = false
    /// Turn we last buzzed for, and how many of `Tuning.buzzAtM` it has had.
    private var buzzTurn: Int?
    private var buzzes = 0
    /// Fixes in a row further than `Tuning.offRouteM` from the route.
    private var offFixes = 0
    private var rerouting = false
    private var lastReroute: Date?

    public init(route: Route, orientation: MapOrientation = .headingUp) {
        self.route = route
        self.orientation = orientation
    }

    /// Follows `route` from its start, with fresh buzzes, and sends its first frame on the next fix.
    public func rerouted(_ route: Route) {
        self.route = route
        (seg, lastSend, lockedHeading, buzzTurn, buzzes, offFixes, rerouting) = (0, nil, nil, nil, 0, 0, false)
    }

    /// The new route could not be fetched; asks again no sooner than `Tuning.rerouteEvery` after the last ask.
    public func rerouteFailed() {
        rerouting = false
    }

    /// Resume with a fresh frame and a new count of consecutive off-route fixes.
    public func locationInterrupted() {
        lastSend = nil
        offFixes = 0
    }

    /// The band may not have the grey layer (its app was still opening): send it again with the next frame.
    public func forgetLayer() {
        anchor = nil
        layerHeading = nil
    }

    public func update(_ here: Point, at time: Date) -> [Effect] {
        guard !done else { return [] }
        let f = frame(route, here: here, hint: seg, orientation: orientation, lockedHeading: lockedHeading)
        let onRoute = f.offRoute <= Tuning.offRouteM
        // Off the route the snap is a guess; keep the last good one so rejoining where we left counts as back.
        if onRoute { seg = f.seg }
        trace = Trace(offM: f.offRoute, toTurnM: f.toTurn, remainM: f.remaining)
        if onRoute && f.remaining < Tuning.arrivedM {
            done = true
            trace.why = "arrived"
            return [.arrived(BandMessage(p: f.poly, y: f.meY, h: f.heading, d: "", i: "Đã đến nơi", v: 1))]
        }
        offFixes = onRoute ? 0 : offFixes + 1
        trace.offFixes = offFixes
        if offFixes >= Tuning.offRouteFixes {
            // Off the route the old frame is wrong: leave "Đang tìm đường lại…" or the error on the band.
            if rerouting { trace.why = "rerouting"; return [] }
            if let lastReroute, time.timeIntervalSince(lastReroute) < Tuning.rerouteEvery { trace.why = "rerouteWait"; return [] }
            (rerouting, lastReroute) = (true, time)
            trace.why = "reroute"
            return [.send(BandMessage(i: "Đang tìm đường lại…")), .reroute(from: here)]
        }
        if buzzTurn != f.turn.at { (buzzTurn, buzzes) = (f.turn.at, 0) }
        let due = Tuning.buzzAtM.filter { f.toTurn < $0 }.count
        let buzz = due > buzzes
        buzzes = max(buzzes, due)
        trace.buzz = buzz
        // GPS fixes jitter around 1 s; without the slack every other fix is dropped and the band gets one every ~2 s.
        if !buzz, let lastSend, time.timeIntervalSince(lastSend) < Tuning.sendEvery - 0.1 { trace.why = "throttled"; return [] }
        trace.why = "send"
        lastSend = time
        lockedHeading = orientation == .headingUp ? f.mapHeading : nil
        var layerPNG: String?, layerAt: [Int]?
        if !streets.isEmpty {
            // Centre the PNG on the map viewport centre so heading-up keeps full pan margin without making a larger PNG.
            let viewAheadM = (Double(f.meY) - Tuning.mapCenterY) * Tuning.metresPerPx
            let mapRad = f.mapHeading * .pi / 180
            let viewCenter = offset(f.snap, east: viewAheadM * sin(mapRad), north: viewAheadM * cos(mapRad))
            // Past the layer's margin or rotated to a new heading → render a new layer.
            let off: Double
            if let anchor, layerHeading == f.mapHeading {
                let (e, n) = local(viewCenter, anchor)
                let (rx, ry) = rotateToScreen(east: e, north: n, headingDeg: f.mapHeading)
                off = max(abs(rx), abs(ry))
            } else {
                off = .infinity
            }
            if off > Tuning.layerMarginPx * Tuning.metresPerPx {
                anchor = viewCenter
                layerHeading = f.mapHeading
                layerPNG = mapImage(streets, around: viewCenter, heading: f.mapHeading,
                                    width: Int(layerW), height: Int(layerH))?.base64EncodedString()
            }
            let (e, n) = local(f.snap, anchor!)
            let (rx, ry) = rotateToScreen(east: e, north: n, headingDeg: f.mapHeading)
            layerAt = [Int((Tuning.meX + rx / Tuning.metresPerPx - layerW / 2).rounded()),
                       Int((Double(f.meY) - ry / Tuning.metresPerPx - layerH / 2).rounded())]
        }
        return [.send(BandMessage(p: f.poly, t: f.marks, s: layerPNG, o: layerAt,
                                  n: f.marks.isEmpty ? nil : f.turn.street, y: f.meY, h: f.heading, a: f.turn.angle,
                                  d: formatDistance(f.toTurn), i: f.turn.text, r: "Còn \(formatDistance(f.remaining))", v: buzz ? 1 : 0))]
    }
}
