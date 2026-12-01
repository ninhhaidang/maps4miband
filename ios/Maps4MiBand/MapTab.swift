import MapKit
import Navigator
import SwiftUI

struct MapTab: View {
    let band: BandConnection
    let nav: Navigation
    let saved: Bool
    let vietmapSaved: Bool
    let inbox: DestinationInbox
    let orientation: MapOrientation
    let openSettings: () -> Void

    @State private var destinations = SavedDestinations()
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var destination: Destination?
    @FocusState private var typing: Bool
    @State private var query = ""
    @State private var places: [Vietmap.Place] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var choice: Task<Void, Never>?
    @State private var choiceError: String?

    private var ridingCamera: MapCameraPosition {
        orientation == .headingUp
            ? .userLocation(followsHeading: true, fallback: .automatic)
            : .userLocation(fallback: .automatic)
    }

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var recents: [Destination] {
        destinations.recent.filter { recent in !destinations.pins.values.contains { $0.id == recent.id } }
    }

    var body: some View {
        MapReader { map in
            Map(position: $camera) {
                if let route = nav.preview {
                    MapPolyline(coordinates: route.points.map(\.coordinate)).stroke(.blue, lineWidth: 6)
                }
                if let destination {
                    Marker(destination.name, coordinate: destination.point.coordinate)
                }
                UserAnnotation()
            }
            .mapControls {
                MapCompass()
                MapUserLocationButton()
            }
            .onTapGesture { typing = false }
            .simultaneousGesture(selectOnHold(map))
            .overlay(alignment: .bottomTrailing) {
                Text("© OpenStreetMap contributors")
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .background(.thinMaterial, in: .rect(cornerRadius: 4))
                    .padding(8)
            }
            .safeAreaInset(edge: .top) {
                if let message = nav.shown, nav.running {
                    RideCard(message: message, band: band)
                        .padding(.horizontal)
                } else {
                    searchBox
                }
            }
            .safeAreaInset(edge: .bottom) {
                if nav.running {
                    VStack(spacing: 6) {
                        if inbox.url != nil {
                            Text("Điểm đến được chia sẻ sẽ hiện sau chuyến đi.").font(.footnote)
                        }
                        Button("Dừng dẫn đường", role: .destructive) { nav.stop() }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.large)
                    }
                    .padding()
                } else if !typing {
                    bottomCard
                }
            }
        }
        .onChange(of: typing) { _, isTyping in
            if isTyping {
                choice?.cancel()
                choice = nil
                choiceError = nil
            } else {
                query = ""
            }
        }
        .onChange(of: nav.running) { _, running in
            if running {
                camera = ridingCamera
            } else {
                if let route = nav.preview { camera = fit(route) }
                receiveSharedDestination()
            }
        }
        .onChange(of: orientation) { _, _ in
            if nav.running { camera = ridingCamera }
        }
        .onChange(of: nav.preview?.points) {
            if !nav.running, let route = nav.preview { camera = fit(route) }
        }
        .onChange(of: vietmapSaved) { _, ready in
            if ready, let destination, nav.preview == nil { plan(to: destination) }
        }
        .onChange(of: inbox.url, initial: true) { receiveSharedDestination() }
    }

    private var searchBox: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Đi đâu?", text: $query)
                    .focused($typing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if typing {
                    Button("Huỷ") { typing = false }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(12)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .task(id: typing && vietmapSaved ? searchText : "") { await search(typing ? searchText : "") }
            if typing { searchResults }
        }
        .padding(.horizontal)
    }

    @ViewBuilder private var searchResults: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if searchText.isEmpty {
                    savedPlaces(limit: 8)
                    if destinations.pins.isEmpty && recents.isEmpty {
                        Text("Nhập địa chỉ hoặc toạ độ.")
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                } else if let point = Point(parsing: searchText) {
                    destinationRow(Destination.pin(point), icon: "mappin")
                } else if !vietmapSaved {
                    Button("Lưu khoá Vietmap", action: openSettings).padding(12)
                } else if searching {
                    ProgressView("Đang tìm địa điểm…").padding(12)
                } else {
                    ForEach(places) { place in
                        placeRow(place.name, subtitle: place.address, icon: "mappin") { choose(place) }
                    }
                    if let searchError { Text(searchError).foregroundStyle(.secondary).padding(12) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let destination {
                destinationCard(destination)
            } else if choice != nil {
                ProgressView("Đang mở điểm đến…")
            } else {
                if let choiceError { Text(choiceError).font(.subheadline) }
                if !vietmapSaved {
                    Button("Thiết lập Vietmap", systemImage: "gearshape", action: openSettings)
                        .buttonStyle(.bordered)
                }
                if destinations.pins.isEmpty && recents.isEmpty {
                    Label("Nhấn giữ bản đồ để chọn điểm đến", systemImage: "mappin")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    savedPlaces(limit: 3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder private func destinationCard(_ destination: Destination) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(destination.name).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if !destination.address.isEmpty, destination.address != destination.name {
                    Text(destination.address).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            pinMenu(destination)
            Button("Bỏ chọn điểm đến", systemImage: "xmark.circle.fill", action: clearDestination)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        if let route = nav.preview {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { routeDetails(route) }
                VStack(alignment: .leading, spacing: 6) { routeDetails(route) }
            }
            .font(.subheadline.weight(.semibold))
            if saved {
                Button { start(destination) } label: {
                    Label("Bắt đầu", systemImage: "location.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(band.busy || nav.planning)
            } else {
                Button("Lưu AuthKey để bắt đầu", action: openSettings).buttonStyle(.bordered)
            }
        } else if !vietmapSaved {
            Button("Lưu khoá Vietmap để xem tuyến", action: openSettings).buttonStyle(.bordered)
        }
        if !nav.status.isEmpty {
            if nav.planning {
                ProgressView(nav.status).font(.subheadline)
            } else {
                Text(nav.status).font(.subheadline).foregroundStyle(.secondary)
                if nav.preview == nil && vietmapSaved {
                    Button("Tìm tuyến lại") { plan(to: destination) }.buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder private func routeDetails(_ route: Route) -> some View {
        Label("Xe máy · \(formatDistance(route.length))", systemImage: "motorcycle")
        if let seconds = route.expectedTravelTime {
            let minutes = max(1, Int((seconds / 60).rounded()))
            let duration = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes]).locale(Locale(identifier: "vi")))
            Label("Khoảng \(duration)", systemImage: "clock")
        }
    }

    private func pinMenu(_ destination: Destination) -> some View {
        Menu("Ghim địa điểm", systemImage: "star") {
            ForEach(SavedDestinations.Pin.allCases) { pin in
                if destinations.pins[pin]?.id == destination.id {
                    Button("Bỏ ghim \(pin.title)", systemImage: "star.slash") { destinations.set(nil, for: pin) }
                } else {
                    Button("Ghim làm \(pin.title)", systemImage: pin.icon) { destinations.set(destination, for: pin) }
                }
            }
        }
        .labelStyle(.iconOnly)
    }

    @ViewBuilder private func savedPlaces(limit: Int) -> some View {
        ForEach(SavedDestinations.Pin.allCases) { pin in
            if let place = destinations.pins[pin] {
                placeRow(pin.title, subtitle: place.name, icon: pin.icon) { select(place) }
                    .contextMenu {
                        Button("Bỏ ghim \(pin.title)", systemImage: "star.slash", role: .destructive) {
                            destinations.set(nil, for: pin)
                        }
                    }
            }
        }
        if !recents.isEmpty {
            Text("Gần đây")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(recents.prefix(limit)) { destinationRow($0, icon: "clock.arrow.circlepath") }
        }
    }

    private func destinationRow(_ destination: Destination, icon: String) -> some View {
        placeRow(destination.name, subtitle: destination.address, icon: icon) { select(destination) }
    }

    private func placeRow(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium))
                    if !subtitle.isEmpty && subtitle != title { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func selectOnHold(_ map: MapProxy) -> some Gesture {
        LongPressGesture(maximumDistance: 12).sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard !nav.running, case .second(true, let drag?) = value,
                      let coordinate = map.convert(drag.startLocation, from: .local) else { return }
                select(Destination.pin(Point(lat: coordinate.latitude, lon: coordinate.longitude)))
            }
    }

    private func fit(_ route: Route) -> MapCameraPosition {
        let points = route.points.map(\.coordinate)
        let rect = MKPolyline(coordinates: points, count: points.count).boundingMapRect
        return .rect(rect.insetBy(dx: -max(250, rect.width / 5), dy: -max(250, rect.height / 5)))
    }

    private func start(_ destination: Destination) {
        nav.start(authKey: Keychain.load(Keychain.authKey) ?? "")
        if nav.running { destinations.remember(destination) }
    }

    private func plan(to destination: Destination) {
        guard let key = Keychain.load(Keychain.vietmapKey), vietmapSaved else { return }
        nav.plan(to: destination.point, vietmapKey: key)
    }

    private func clearDestination() {
        choice?.cancel()
        choice = nil
        choiceError = nil
        destination = nil
        nav.cancelPlan()
    }

    private func select(_ destination: Destination) {
        clearDestination()
        show(destination)
    }

    private func show(_ destination: Destination) {
        self.destination = destination
        typing = false
        query = ""
        plan(to: destination)
    }

    private func search(_ text: String) async {
        guard !Task.isCancelled else { return }
        searching = false
        places = []
        searchError = nil
        guard text.count >= 2, Point(parsing: text) == nil, vietmapSaved,
              let key = Keychain.load(Keychain.vietmapKey) else { return }
        searching = true
        do {
            try await Task.sleep(for: .milliseconds(300))
            let found = try await Vietmap.search(text, near: nav.here, apiKey: key)
            try Task.checkCancellation()
            places = found
            if found.isEmpty { searchError = "Không tìm thấy “\(text)”." }
            searching = false
        } catch where !Task.isCancelled {
            searchError = Vietmap.Failure.message(for: error)
            searching = false
        } catch {}
    }

    private func choose(_ place: Vietmap.Place) {
        guard let key = Keychain.load(Keychain.vietmapKey) else { return }
        resolve {
            let point = try await Vietmap.point(of: place, apiKey: key)
            return .destination(Destination(name: place.name, address: place.address, point: point))
        }
    }

    private func receiveSharedDestination() {
        guard !nav.running, let url = inbox.url else { return }
        inbox.url = nil
        resolve { try await SharedMapsLink.resolve(url) }
    }

    private func resolve(_ load: @escaping () async throws -> SharedMapsLink) {
        clearDestination()
        typing = false
        query = ""
        choice = Task {
            defer { if !Task.isCancelled { choice = nil } }
            do {
                let link = try await load()
                try Task.checkCancellation()
                switch link {
                case .destination(let destination): show(destination)
                case .search(let text):
                    query = text
                    typing = true
                }
            } catch where !Task.isCancelled {
                choiceError = Vietmap.Failure.message(for: error)
            } catch {}
        }
    }
}

extension Point {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}
