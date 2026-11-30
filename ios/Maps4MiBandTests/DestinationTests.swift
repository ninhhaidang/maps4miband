import Navigator
import XCTest
@testable import Maps4MiBand

final class DestinationTests: XCTestCase {
    func testAppleMapsSharedPlacePreservesItsNameAddressAndPoint() throws {
        let url = try XCTUnwrap(URL(string: "https://maps.apple.com/place?address=H%C3%A0%20N%E1%BB%99i&coordinate=21.004,105.8&name=Ga%20H%C3%A0%20N%E1%BB%99i"))
        let expected = Destination(name: "Ga Hà Nội", address: "Hà Nội", point: Point(lat: 21.004, lon: 105.8))
        XCTAssertEqual(SharedMapsLink.parse(url), .destination(expected))
    }

    func testGoogleMapsUsesPlaceCoordinatesRatherThanMapCenter() throws {
        let url = try XCTUnwrap(URL(string: "https://www.google.com/maps/place/Ga+Hanoi/@21.12,105.13,17z/data=!3d21.004!4d105.8"))
        let expected = Destination(name: "Ga Hanoi", address: "21.004000,105.800000",
                                   point: Point(lat: 21.004, lon: 105.8))
        XCTAssertEqual(SharedMapsLink.parse(url), .destination(expected))
    }

    func testTextLinksGoThroughSearchAndOtherHostsAreRejected() throws {
        let search = try XCTUnwrap(URL(string: "https://www.google.com/maps/search/?api=1&query=Ga+Ha+Noi"))
        XCTAssertEqual(SharedMapsLink.parse(search), .search("Ga Ha Noi"))

        let unknown = try XCTUnwrap(URL(string: "https://maps.apple.com.example.com/?ll=21.004,105.8"))
        XCTAssertNil(SharedMapsLink.parse(unknown))
        let mapCenter = try XCTUnwrap(URL(string: "https://www.google.com/maps/@21.004,105.8,17z"))
        XCTAssertNil(SharedMapsLink.parse(mapCenter))
    }

    func testAppleMapsShareExtractsTheURLFromTheMapItemText() throws {
        let link = "https://maps.apple.com/place?address=Thanh%20Xuan,%20Ha%20Noi&coordinate=21.004000,105.800000&name=Thanh%20Xuan&map=explore"
        let url = try XCTUnwrap(SharedMapsLink.url(in: "Map Item\n\(link)\nTest destination"))
        XCTAssertEqual(url.absoluteString, link)
        XCTAssertEqual(SharedMapsLink.url(in: "Google Maps\nhttps://maps.app.goo.gl/destination")?.host, "maps.app.goo.gl")
        XCTAssertNil(SharedMapsLink.url(in: "https://example.com/?q=maps.apple.com"))
    }

    @MainActor
    func testRecentsAndPinsSurviveRelaunchAndRecentsDeduplicate() throws {
        let suite = "DestinationTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = Destination.pin(Point(lat: 21.004, lon: 105.8))
        let work = Destination.pin(Point(lat: 21.010, lon: 105.9))
        let destinations = SavedDestinations(defaults: defaults)
        destinations.remember(home)
        destinations.remember(work)
        destinations.remember(home)
        destinations.set(home, for: .home)
        destinations.set(work, for: .work)

        let reopened = SavedDestinations(defaults: defaults)
        XCTAssertEqual(reopened.recent, [home, work])
        XCTAssertEqual(reopened.pins, [.home: home, .work: work])
        reopened.set(nil, for: .home)
        XCTAssertEqual(SavedDestinations(defaults: defaults).pins, [.work: work])
    }
}
