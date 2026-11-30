import XCTest
@testable import Maps4MiBand

final class LogTests: XCTestCase {
    func testKeepsOnlyTheNewest5000Lines() {
        let log = Log()
        for i in 0..<5003 { log.add(.gps, "fix \(i)") }
        XCTAssertEqual(log.lines.count, 5000)
        XCTAssertEqual(log.lines.first?.text, "fix 3")
        XCTAssertEqual(log.lines.last?.text, "fix 5002")
    }

    func testCountsErrorsUntilSeen() {
        let log = Log()
        log.add(.band, "Đã kết nối.")
        log.add(.band, "Lỗi: Mất kết nối với vòng.")
        log.add(.vietmap, "Lỗi: HTTP 401")
        XCTAssertEqual(log.unseenErrors, 2)
        log.seen()
        XCTAssertEqual(log.unseenErrors, 0)
        log.add(.nav, "Lỗi: Mất mạng")
        XCTAssertEqual(log.unseenErrors, 1)
    }

    func testRecentEntriesSearchRawTextWithCombinedFilters() {
        let log = Log()
        log.add(.vietmap, "HTTP 200, 0.4 s /api/route/v4")
        log.add(.band, "Lỗi: Mất kết nối với vòng.")
        log.add(.vietmap, "Lỗi: HTTP 401, 0.25 s /api/route/v4")

        XCTAssertEqual(log.recent(source: nil, errorsOnly: false, matching: "").map(\.id), [2, 1, 0])
        XCTAssertEqual(log.recent(source: .vietmap, errorsOnly: true, matching: " loi: http ").map(\.id), [2])
        XCTAssertEqual(log.recent(source: nil, errorsOnly: false, matching: "/api/route/v4").map(\.id), [2, 0])
        XCTAssertEqual(log.recent(source: .gps, errorsOnly: false, matching: "HTTP").count, 0)
    }

    func testReportIsTheDeviceHeaderThenOneJSONRecordPerLineOldestFirst() throws {
        let log = Log()
        log.add(.band, "Đã kết nối.")
        log.add(.vietmap, "HTTP 200")
        let lines = log.report().components(separatedBy: "\n")
        XCTAssertTrue(lines[1].hasPrefix("iOS "), lines[1])
        let records = try lines.drop { !$0.hasPrefix("{") }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        XCTAssertEqual(records.map { $0["src"] as? String }, ["band", "vietmap"])
        XCTAssertEqual(records.map { $0["msg"] as? String }, ["Đã kết nối.", "HTTP 200"])
    }

    func testWritesEveryLineToAFileAsItHappensAndKeepsTheNewestFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["20250101-000000", "20250102-000000", "20250103-000000"] {
            FileManager.default.createFile(atPath: folder.appending(path: "\(name).jsonl").path, contents: nil)
        }

        let log = Log(folder: folder, keep: 3)
        log.add(.gps, "fix", ["lat": 21.0, "acc": Double.nan, "nav": ["why": "send"]], event: "gps.fix")
        log.ride = "r1"
        log.add(.band, "Lỗi: Mất kết nối với vòng.")
        log.add(.nav, "Không hiện được Live Activity", level: .warn)

        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(files.count, 3, "two old ones and this launch's")
        XCTAssertFalse(files.contains("20250101-000000.jsonl"))
        // Read while the log is still open: nothing waits for a close that a killed app never gets to.
        let text = try String(contentsOf: XCTUnwrap(log.file), encoding: .utf8)
        let records = try text.split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records[0]["ev"] as? String, "gps.fix")
        let f = try XCTUnwrap(records[0]["f"] as? [String: Any])
        XCTAssertEqual(f["lat"] as? Double, 21.0)
        XCTAssertTrue(f["acc"] is NSNull, "NaN becomes null rather than losing the line")
        XCTAssertNil(records[0]["ride"])
        XCTAssertEqual(records[1]["ride"] as? String, "r1")
        XCTAssertEqual(records.map { $0["lvl"] as? String }, ["info", "error", "warn"])
        XCTAssertEqual(records.map { $0["seq"] as? Int }, [0, 1, 2])
        XCTAssertEqual(log.lines.map(\.json), text.split(separator: "\n").map(String.init))
    }
}
