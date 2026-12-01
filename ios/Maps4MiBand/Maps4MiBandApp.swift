import Navigator
import SwiftUI

let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Maps4MiBand"

@main
struct Maps4MiBandApp: App {
    init() {
        let info = Bundle.main.infoDictionary
        Log.shared.add(.app, "Khởi động \(appName)", [
            "version": info?["CFBundleShortVersionString"] as? String ?? "?",
            "build": info?["CFBundleVersion"] as? String ?? "?",
            // The commit isn't the code that ran in a dirty tree; the binary's date is.
            "built": (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate.map { $0.formatted(.iso8601) } ?? "?",
            "ios": UIDevice.current.systemVersion,
            "model": Log.model,
            "rpkBytes": bundledRpk?.count ?? 0,
            "authKey": Keychain.load(Keychain.authKey) != nil,
            "vietmapKey": Keychain.load(Keychain.vietmapKey) != nil,
            "orientation": (UserDefaults.standard.string(forKey: "mapOrientation")
                            .flatMap(MapOrientation.init(rawValue:)) ?? .headingUp).rawValue,
            "tuning": Tuning.logged,
        ], event: "app.launch")
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

/// The quick app build bundled by the "Bundle band .rpk" build phase (newest band/dist/*.rpk), if there was one.
let bundledRpk = Bundle.main.url(forResource: "band", withExtension: "rpk").flatMap { try? Data(contentsOf: $0) }

/// One screen in the quick app's message format (BandMessage): a left turn 160 m ahead.
func sampleFrame(for orientation: MapOrientation) -> Data {
    let y = Int(orientation.meY)
    return BandMessage(
        p: [106, y + 50, 106, y, 106, y - 80, 40, y - 80],
        t: [106, y - 80],
        n: "Phố Tôn Đức Thắng",
        y: y,
        h: 0,
        a: -90,
        d: "160 m",
        i: "Rẽ trái vào Phố Tôn Đức Thắng",
        r: "Còn 1.6 km",
        v: 1
    ).json
}

struct ContentView: View {
    private enum Screen { case map, log, settings }

    @State private var band: BandConnection
    @State private var nav: Navigation
    @State private var saved = Keychain.load(Keychain.authKey) != nil
    @State private var vietmapSaved = Keychain.load(Keychain.vietmapKey) != nil
    @AppStorage("mapOrientation") private var orientation: MapOrientation = .headingUp
    @State private var screen = Screen.map
    private let inbox = DestinationInbox.shared

    init() {
        let band = BandConnection(log: .shared)
        _band = State(initialValue: band)
        _nav = State(initialValue: Navigation(band: band))
    }

    var body: some View {
        TabView(selection: $screen) {
            MapTab(band: band, nav: nav, saved: saved, vietmapSaved: vietmapSaved, inbox: inbox,
                   orientation: orientation) {
                screen = .settings
            }
                .tabItem { Label("Bản đồ", systemImage: "map") }
                .tag(Screen.map)
            LogView(log: band.log)
                .tabItem { Label("Nhật ký", systemImage: "list.bullet.rectangle") }
                .badge(band.log.unseenErrors)
                .tag(Screen.log)
            SettingsView(band: band, saved: $saved, vietmapSaved: $vietmapSaved, orientation: $orientation)
                .tabItem { Label("Cài đặt", systemImage: "gearshape") }
                .tag(Screen.settings)
        }
        // Here rather than in init: SwiftUI may build this view again, and only the band kept in @State has the log on screen.
        .task {
            Vietmap.onRequest = { [log = band.log] url, status, seconds in
                let what = status == 0 ? "không có phản hồi" : "HTTP \(status)"
                let duration = String(format: "%.2f s", seconds)
                let line = "\(status == 200 ? "" : "Lỗi: ")\(what), \(duration)  \(url)"
                DispatchQueue.main.async { log.add(.vietmap, line) }
            }
        }
        .onChange(of: orientation, initial: true) { _, next in
            nav.orientation = next
        }
        .onChange(of: inbox.url, initial: true) { _, url in
            if url != nil { screen = .map }
        }
        // Errors that come in while the log is on screen are seen already.
        .onChange(of: screen == .log && band.log.unseenErrors > 0) { _, unseen in
            if unseen { band.log.seen() }
        }
    }
}
