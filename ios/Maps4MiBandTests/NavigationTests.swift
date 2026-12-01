import CoreLocation
import Navigator
import XCTest
@testable import Maps4MiBand

/// About 450 m due north, with a right turn half way.
private let straight = Route(
    points: [Point(lat: 21.000, lon: 105.8), Point(lat: 21.002, lon: 105.8), Point(lat: 21.004, lon: 105.8)],
    maneuvers: [Maneuver(at: 0, text: "Xuất phát", angle: nil), Maneuver(at: 1, text: "Rẽ phải vào Phố Thử", angle: 90),
                Maneuver(at: 2, text: "Đến nơi", angle: nil)])
private let destination = Point(lat: 21.004, lon: 105.8)

@MainActor
final class NavigationTests: XCTestCase {
    private func fix(_ nav: Navigation, _ p: Point, age: TimeInterval = 0, accuracy: CLLocationAccuracy = 5) {
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), altitude: 0,
                                  horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: Date(timeIntervalSinceNow: -age))
        nav.locationManager(CLLocationManager(), didUpdateLocations: [location])
    }

    /// Lets the route request started by a fix finish.
    private func settle(_ nav: Navigation) async throws {
        for _ in 0..<100 where nav.planning { try await Task.sleep(for: .milliseconds(10)) }
    }

    func testStartFollowsThePreviewedRouteWithoutAskingVietmapAgain() async throws {
        var asked: [(Point, Point, String)] = []
        let band = BandConnection()
        let nav = Navigation(band: band) { from, to, key in
            asked.append((from, to, key))
            return straight
        } fetchStreets: { _ in [] }
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked.first?.0, straight.points[0])
        XCTAssertEqual(asked.first?.1, destination)
        XCTAssertEqual(asked.first?.2, "vm-key")
        XCTAssertEqual(nav.preview?.points, straight.points)

        nav.start(authKey: String(repeating: "0", count: 32))
        XCTAssertTrue(nav.running)
        fix(nav, straight.points[0])
        // Long enough for a route request, had one been started, to reach the fake.
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(asked.count, 1)
        // The card on the phone shows the very message the band got.
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")
        XCTAssertEqual(nav.shown?.a, 90)
        // The log keeps the exact JSON the band got.
        let sent = try XCTUnwrap(nav.shown.map { String(decoding: $0.json, as: UTF8.self) })
        XCTAssertTrue(band.log.lines.contains { $0.source == .nav && $0.text == sent }, sent)
        // For an agent reading the file: the band's lines and every fix carry the ride, the fix what the navigator did.
        let records = band.log.lines.compactMap { try? JSONSerialization.jsonObject(with: Data($0.json.utf8)) as? [String: Any] }
        let ride = try XCTUnwrap(band.log.ride)
        XCTAssertTrue(records.contains { $0["src"] as? String == "band" && $0["ride"] as? String == ride })
        let gpsFix = try XCTUnwrap(records.last { $0["ev"] as? String == "gps.fix" })
        XCTAssertEqual(gpsFix["ride"] as? String, ride)
        XCTAssertEqual(((gpsFix["f"] as? [String: Any])?["nav"] as? [String: Any])?["why"] as? String, "send")
        nav.stop()
        XCTAssertNil(nav.shown)
    }

    /// Planned and started on `straight`; the band in tests never opens the quick app, so every screen waits.
    private func started(gpsFreshness: TimeInterval = 10) async throws -> (Navigation, BandConnection) {
        let band = BandConnection(write: { _ in })
        let nav = Navigation(band: band, fetchRoute: { _, _, _ in straight }, gpsFreshness: gpsFreshness,
                             fetchStreets: { _ in [] })
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        nav.start(authKey: String(repeating: "0", count: 32))
        XCTAssertTrue(nav.running)
        return (nav, band)
    }

    private func screensSent(_ band: BandConnection) -> [String] {
        band.log.lines.filter { $0.source == .nav && $0.text.hasPrefix("{\"a\"") }.map(\.text)
    }

    func testABuzzStillWaitingForTheQuickAppIsCarriedOntoTheScreenThatReplacesIt() async throws {
        let (nav, _) = try await started()
        // About 190 m before the turn: the 200 m buzz.
        let near = Point(lat: 21.0003, lon: 105.8)
        fix(nav, near)
        XCTAssertEqual(nav.shown?.v, 1)
        // Off the route three times: "Đang tìm đường lại…" replaces the waiting screen right away.
        let off = Point(lat: 21.0003, lon: 105.802)
        for _ in 0..<3 { fix(nav, off) }
        XCTAssertEqual(nav.shown?.i, "Đang tìm đường lại…")
        XCTAssertEqual(nav.shown?.v, 1, "the buzz never left the phone")
        nav.stop()
    }

    func testFixesThatArriveTogetherSendOneScreen() async throws {
        let (nav, band) = try await started()
        // iOS hands over fixes held back while the app was away, seconds apart by their own clocks.
        fix(nav, straight.points[0], age: 5.2)
        fix(nav, straight.points[0], age: 3.3)
        fix(nav, straight.points[0], age: 1.4)
        XCTAssertEqual(screensSent(band).count, 1)
        nav.stop()
    }

    func testWeakFixesCannotTriggerReroutingOrArrival() async throws {
        let (nav, _) = try await started()
        defer { nav.stop() }
        let nearTurn = Point(lat: 21.0003, lon: 105.8)
        let offRoute = Point(lat: 21.0003, lon: 105.802)
        fix(nav, nearTurn)
        XCTAssertEqual(nav.shown?.v, 1)
        for _ in 0..<2 { fix(nav, offRoute) }

        fix(nav, destination, accuracy: 85)
        for _ in 0..<3 { fix(nav, offRoute, accuracy: 85) }
        XCTAssertTrue(nav.running)
        XCTAssertEqual(nav.shown, BandMessage(i: "Tín hiệu GPS yếu"))

        fix(nav, offRoute)
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử", "one good off-route fix starts a fresh count")
        fix(nav, destination)
        XCTAssertFalse(nav.running)
        XCTAssertEqual(nav.status, "Đã đến nơi.")
    }

    func testShowsWeakGPSWhenFixesStopAndResumesOnTheNextFix() async throws {
        let (nav, _) = try await started(gpsFreshness: 0.25)
        defer { nav.stop() }
        fix(nav, straight.points[0])
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")

        for _ in 0..<100 where nav.shown?.i != "Tín hiệu GPS yếu" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(nav.shown, BandMessage(i: "Tín hiệu GPS yếu"))

        fix(nav, destination, age: 12)
        XCTAssertEqual(nav.shown?.i, "Tín hiệu GPS yếu")
        fix(nav, straight.points[0])
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")
    }

    func testBluetoothDisconnectDoesNotStopTheRide() async throws {
        let (nav, band) = try await started()
        defer { nav.stop() }
        fix(nav, straight.points[0])
        band.transportDisconnected()

        fix(nav, Point(lat: 21.0019, lon: 105.8))
        XCTAssertTrue(nav.running)
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")
        XCTAssertEqual(nav.shown?.d, "10 m")

        nav.stop()
        XCTAssertFalse(band.busy)
        XCTAssertNil(band.rideConnection)
    }

    func testReroutesAfterVietmapFailsAndSendsTheNewTurnToTheBand() async throws {
        let off = Point(lat: 21.0003, lon: 105.802)
        let retryFrom = Point(lat: 21.0008, lon: 105.802)
        let newRoute = Route(
            points: [retryFrom, Point(lat: 21.002, lon: 105.802), destination],
            maneuvers: [Maneuver(at: 0, text: "Xuất phát", angle: nil),
                        Maneuver(at: 1, text: "Rẽ trái vào Phố Mới", angle: -90),
                        Maneuver(at: 2, text: "Đến nơi", angle: nil)])
        var now = Date(timeIntervalSince1970: 0)
        var writes: [Data] = []
        var requests: [Point] = []
        let (waiting, failRequest) = AsyncStream<Void>.makeStream()
        let band = BandConnection(write: { writes.append($0) }, nonce: { V.phoneNonce })
        let nav = Navigation(band: band) { from, to, key in
            XCTAssertEqual(to, destination)
            XCTAssertEqual(key, "vm-key")
            requests.append(from)
            switch requests.count {
            case 1: return straight
            case 2:
                for await _ in waiting {}
                throw Vietmap.Failure.offline
            default: return newRoute
            }
        } now: { now } fetchStreets: { _ in [] }
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        nav.start(authKey: V.authKey)
        defer {
            failRequest.finish()
            nav.stop()
        }
        for reply in [V.bandSessionReply, V.bandVerify, V.bandConfirm, V.bandList, V.bandAsksStatus] {
            band.receive(reply)
        }
        XCTAssertFalse(band.opening)
        fix(nav, Point(lat: 21.0003, lon: 105.8))
        XCTAssertEqual(nav.shown?.v, 1)

        fix(nav, off)
        fix(nav, off)
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")
        let beforeReroute = writes.count
        fix(nav, off)
        XCTAssertEqual(nav.shown?.i, "Đang tìm đường lại…")
        XCTAssertGreaterThan(writes.count, beforeReroute)

        for _ in 0..<100 where requests.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(requests, [straight.points[0], off])
        let whileWaiting = writes.count
        fix(nav, retryFrom)
        XCTAssertEqual(writes.count, whileWaiting)
        failRequest.finish()

        let error = "Lỗi: Mất mạng, không gọi được Vietmap"
        for _ in 0..<100 where nav.shown?.i != error { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(nav.shown?.i, error)
        XCTAssertEqual(nav.status, error + ". Sẽ thử lại.")
        XCTAssertGreaterThan(writes.count, whileWaiting)

        let afterError = writes.count
        now += 9.999
        fix(nav, retryFrom)
        XCTAssertEqual(writes.count, afterError)
        XCTAssertEqual(nav.shown?.i, error)
        now = Date(timeIntervalSince1970: 10)
        fix(nav, retryFrom)
        XCTAssertEqual(nav.shown?.i, "Đang tìm đường lại…")
        for _ in 0..<100 where nav.preview?.points != newRoute.points { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(requests, [straight.points[0], off, retryFrom])
        XCTAssertEqual(nav.preview?.points, newRoute.points)

        let beforeNewTurn = writes.count
        fix(nav, retryFrom)
        XCTAssertEqual(nav.shown?.i, "Rẽ trái vào Phố Mới")
        XCTAssertEqual(nav.shown?.a, -90)
        XCTAssertEqual(nav.shown?.v, 1, "the first turn on the new route buzzes again")
        XCTAssertGreaterThan(writes.count, beforeNewTurn)
    }

    func testAFailedPreviewSaysWhyAndCannotStart() async throws {
        let nav = Navigation(band: BandConnection()) { _, _, _ in throw Vietmap.Failure.offline } fetchStreets: { _ in [] }
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        XCTAssertNil(nav.preview)
        XCTAssertEqual(nav.status, "Lỗi: Mất mạng, không gọi được Vietmap")
        nav.start(authKey: String(repeating: "0", count: 32))
        XCTAssertFalse(nav.running)
    }

    /// Waits for the log line saying how the streets request went.
    private func streetsIn(_ band: BandConnection) async throws -> Log.Line? {
        for _ in 0..<100 {
            if let line = band.log.lines.first(where: { $0.text.contains("đường xung quanh") || $0.text.hasPrefix("Đường xung quanh") }) {
                return line
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    /// Crosses `straight` at its turn, 100 m each way.
    private let crossing = [[Point(lat: 21.002, lon: 105.799), Point(lat: 21.002, lon: 105.801)]]

    func testStreetsLoadInTheBackgroundWithoutHoldingUpThePreviewOrStart() async throws {
        let band = BandConnection()
        let (gate, open) = AsyncStream<Void>.makeStream()
        var askedAlong: [Point] = []
        let nav = Navigation(band: band) { _, _, _ in straight } fetchStreets: { along in
            askedAlong = along
            for await _ in gate { break }
            return self.crossing
        }
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        XCTAssertNotNil(nav.preview, "the route shows while the streets are still being looked up")
        XCTAssertEqual(askedAlong, straight.points)

        open.yield()
        let line = try await streetsIn(band)
        XCTAssertEqual(line?.text, "Đường xung quanh: 1 đường từ OpenStreetMap")
        // Right after: the band in tests gives up within a second.
        nav.start(authKey: String(repeating: "0", count: 32))
        fix(nav, straight.points[0])
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")
        let picture = try XCTUnwrap(nav.shown?.s)
        XCTAssertTrue(band.log.lines.contains { $0.text.contains(#""s":"<ảnh \#(picture.count) ký tự base64>""#) },
                      "the log has the picture's size, not its base64")
        nav.stop()
    }

    func testWithoutStreetsItStillNavigatesAndLogsOneLineButNoError() async throws {
        let band = BandConnection()
        let nav = Navigation(band: band) { _, _, _ in straight } fetchStreets: { _ in throw CocoaError(.fileReadNoSuchFile) }
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        let logged = try await streetsIn(band)
        let line = try XCTUnwrap(logged)
        XCTAssertFalse(line.error, "no badge on Nhật ký: \(line.text)")
        XCTAssertTrue(line.text.hasPrefix("Không đọc được đường xung quanh"), line.text)
        nav.start(authKey: String(repeating: "0", count: 32))
        fix(nav, straight.points[0])
        XCTAssertEqual(nav.shown?.i, "Rẽ phải vào Phố Thử")
        XCTAssertNil(nav.shown?.s)
        XCTAssertEqual(band.log.lines.filter { $0.text.contains("đường xung quanh") }.count, 1)
        nav.stop()
    }

    func testOrientationChangeMidRideTakesEffectOnNextFix() async throws {
        let band = BandConnection(write: { _ in })
        let nav = Navigation(band: band, fetchRoute: { _, _, _ in straight }, fetchStreets: { _ in self.crossing })
        nav.plan(to: destination, vietmapKey: "vm-key")
        fix(nav, straight.points[0])
        try await settle(nav)
        nav.start(authKey: String(repeating: "0", count: 32))
        defer { nav.stop() }

        fix(nav, straight.points[0])
        XCTAssertEqual(nav.shown?.y, 460)
        XCTAssertNotNil(nav.shown?.s)

        nav.orientation = .northUp
        fix(nav, straight.points[0])
        XCTAssertEqual(nav.shown?.y, 345)
        XCTAssertNotNil(nav.shown?.s)
    }
}
