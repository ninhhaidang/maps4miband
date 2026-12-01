import Foundation
@testable import Navigator
import XCTest

/// Ported from the legacy Android NavTest, on the real Vietmap route instead of OSRM.
final class FrameTests: XCTestCase {
    let route = try! Vietmap.parse(fixture, status: 200)

    func testAtTheStartTheNextTurnIsTheFirstManeuverAhead() {
        let f = frame(route, here: route.points[0], hint: 0, orientation: .northUp)
        XCTAssertEqual(f.turn, route.maneuvers[1])
        XCTAssertEqual(f.toTurn, 81, accuracy: 2) // haversine to point 2
        XCTAssertEqual(f.remaining, 1421, accuracy: 2)
        XCTAssertEqual(f.offRoute, 0, accuracy: 1)
        XCTAssertEqual(Array(f.poly.prefix(2)), [106, 345]) // rider is drawn at the marker
    }

    func testNorthIsUpWhicheverWayTheRouteGoes() {
        // 100 m east, then 100 m south: east is right, south is down.
        let o = Point(lat: 21, lon: 105.8)
        let east = Point(lat: 21, lon: 105.8 + 100 / (111_320 * cos(21 * Double.pi / 180)))
        let south = Point(lat: east.lat - 100 / 111_320, lon: east.lon)
        let r = Route(points: [o, east, south], maneuvers: [
            Maneuver(at: 0, text: "", angle: nil), Maneuver(at: 1, text: "", angle: 90), Maneuver(at: 2, text: "", angle: nil),
        ])
        let f = frame(r, here: o, hint: 0, orientation: .northUp)
        XCTAssertEqual(f.poly, [106, 345, 156, 345, 156, 395])
        XCTAssertEqual(f.toTurn, 100, accuracy: 1)
        // The rider's arrow points along the route: east, then south after the turn.
        XCTAssertEqual(f.heading, 90)
        XCTAssertEqual(frame(r, here: south, hint: 1, orientation: .northUp).heading, 180)
    }

    func testHeadingUpPutsRiderNearBottomAndPointsRouteUp() {
        // 100 m east, then 100 m south: heading east points straight up from (106, 460), then turns right.
        let o = Point(lat: 21, lon: 105.8)
        let east = Point(lat: 21, lon: 105.8 + 100 / (111_320 * cos(21 * Double.pi / 180)))
        let south = Point(lat: east.lat - 100 / 111_320, lon: east.lon)
        let r = Route(points: [o, east, south], maneuvers: [
            Maneuver(at: 0, text: "", angle: nil), Maneuver(at: 1, text: "", angle: 90), Maneuver(at: 2, text: "", angle: nil),
        ])
        let f = frame(r, here: o, hint: 0)
        XCTAssertEqual(f.meY, 460)
        XCTAssertEqual(f.mapHeading, 90, accuracy: 0.1)
        XCTAssertEqual(f.heading, 0)
        XCTAssertEqual(f.poly, [106, 460, 106, 410, 156, 410])
    }

    func testHeadingUpHoldsLockedAngleUnderThresholdAndRotatesPastIt() {
        let o = Point(lat: 21, lon: 105.8)
        let mLon = 1 / (111_320 * cos(21 * Double.pi / 180))
        let mLat = 1 / 111_320.0
        func step(from p: Point, headingDeg: Double, distM: Double) -> Point {
            let rad = headingDeg * .pi / 180
            return Point(lat: p.lat + distM * cos(rad) * mLat, lon: p.lon + distM * sin(rad) * mLon)
        }
        // 100 m at 355°, then 100 m at 5° (+10° across 0°), then 100 m at 330° (-25° from 355°).
        let p1 = step(from: o, headingDeg: 355, distM: 100)
        let p2 = step(from: p1, headingDeg: 5, distM: 100)
        let p3 = step(from: p2, headingDeg: 330, distM: 100)
        let r = Route(points: [o, p1, p2, p3], maneuvers: [
            Maneuver(at: 0, text: "", angle: nil), Maneuver(at: 3, text: "", angle: nil),
        ])

        let f0 = frame(r, here: o, hint: 0)
        XCTAssertEqual(f0.mapHeading, 355, accuracy: 0.5)
        XCTAssertEqual(f0.heading, 0)

        let f1 = frame(r, here: p1, hint: 1, orientation: .headingUp, lockedHeading: f0.mapHeading)
        XCTAssertEqual(f1.mapHeading, f0.mapHeading, accuracy: 0.01, "10° curve stays locked across north")
        XCTAssertEqual(f1.heading, 10)

        let f2 = frame(r, here: p2, hint: 2, orientation: .headingUp, lockedHeading: f1.mapHeading)
        XCTAssertEqual(f2.mapHeading, 330, accuracy: 0.5, "25° divergence rotates map to the new heading")
        XCTAssertEqual(f2.heading, 0)
    }

    func testAfterTheUturnItDoesNotSnapBackToTheOutboundLeg() {
        let uturn = route.maneuvers[3].at
        XCTAssertEqual(route.maneuvers[3].text, "Quay đầu vào Nguyễn Trãi")
        // Halfway down the outbound leg on Nguyễn Trãi, which the return leg retraces.
        let p = route.points[(route.maneuvers[2].at + uturn) / 2]
        let f = frame(route, here: p, hint: uturn)
        XCTAssertGreaterThanOrEqual(f.seg, uturn)
        XCTAssertEqual(f.turn, route.maneuvers[4])
    }

    func testReportsHowFarOffTheRouteWeAre() {
        let p = route.points[0]
        let f = frame(route, here: Point(lat: p.lat + 0.002, lon: p.lon), hint: 0) // ~220 m north
        XCTAssertGreaterThan(f.offRoute, 100)
    }

    func testFormatsDistances() {
        XCTAssertEqual(formatDistance(83), "80 m")
        XCTAssertEqual(formatDistance(1634), "1.6 km")
    }
}
