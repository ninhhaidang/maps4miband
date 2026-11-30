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
            "tuning": Tuning.logged,
        ], event: "app.launch")
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

/// The quick app build bundled by the "Bundle band .rpk" build phase (newest band/dist/*.rpk), if there was one.
let bundledRpk = Bundle.main.url(forResource: "band", withExtension: "rpk").flatMap { try? Data(contentsOf: $0) }

/// One screen in the quick app's message format (BandMessage): rider at 106,345 north up, a left turn 160 m north.
let sampleFrame = Data(#"{"p":[106,395,106,345,106,265,40,265],"t":[106,265],"n":"Phố Tôn Đức Thắng","a":-90,"d":"160 m","i":"Rẽ trái vào Phố Tôn Đức Thắng","r":"Còn 1.6 km","v":1}"#.utf8)

struct ContentView: View {
    private enum Screen { case map, log, settings }

    @State private var band: BandConnection
    @State private var nav: Navigation
    @State private var saved = Keychain.load(Keychain.authKey) != nil
    @State private var vietmapSaved = Keychain.load(Keychain.vietmapKey) != nil
    @State private var screen = Screen.map
    private let inbox = DestinationInbox.shared

    init() {
        let band = BandConnection(log: .shared)
        _band = State(initialValue: band)
        _nav = State(initialValue: Navigation(band: band))
    }

    var body: some View {
        TabView(selection: $screen) {
            MapTab(band: band, nav: nav, saved: saved, vietmapSaved: vietmapSaved, inbox: inbox) {
                screen = .settings
            }
                .tabItem { Label("Bản đồ", systemImage: "map") }
                .tag(Screen.map)
            LogView(log: band.log)
                .tabItem { Label("Nhật ký", systemImage: "list.bullet.rectangle") }
                .badge(band.log.unseenErrors)
                .tag(Screen.log)
            SettingsView(band: band, saved: $saved, vietmapSaved: $vietmapSaved)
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
        .onChange(of: inbox.url, initial: true) { _, url in
            if url != nil { screen = .map }
        }
        // Errors that come in while the log is on screen are seen already.
        .onChange(of: screen == .log && band.log.unseenErrors > 0) { _, unseen in
            if unseen { band.log.seen() }
        }
    }
}
