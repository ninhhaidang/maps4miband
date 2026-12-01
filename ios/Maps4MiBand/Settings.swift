import BandLink
import Navigator
import SwiftUI

struct SettingsView: View {
    let band: BandConnection
    @Binding var saved: Bool
    @Binding var vietmapSaved: Bool
    @Binding var orientation: MapOrientation
    @State private var authKey = Keychain.load(Keychain.authKey) ?? ""
    @State private var vietmapKey = Keychain.load(Keychain.vietmapKey) ?? ""
    @State private var keyError: String?
    @AppStorage("bandAppInstalled") private var installed = false
    @AppStorage("bandTestSent") private var testSent = false

    private var authDraft: String { authKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var vietmapDraft: String { vietmapKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("AuthKey của vòng", text: $authKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button("Lưu AuthKey") { saveAuthKey() }
                        .disabled(authDraft.isEmpty || band.busy)
                    SecureField("Khoá Vietmap", text: $vietmapKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button("Lưu khoá Vietmap") {
                        if Keychain.save(vietmapDraft, as: Keychain.vietmapKey) {
                            vietmapSaved = true
                            keyError = nil
                        } else {
                            keyError = "Không lưu được khoá Vietmap. Hãy thử lại."
                        }
                    }
                    .disabled(vietmapDraft.isEmpty)
                    if let keyError { Text(keyError).foregroundStyle(.red) }
                } header: {
                    setupStep("Lưu khoá", done: saved && vietmapSaved)
                } footer: {
                    Text(keysStatus)
                }

                Section {
                    Button(band.progress == nil ? "Cài app lên vòng" : "Đang cài…") {
                        guard let rpk = bundledRpk, let key = Keychain.load(Keychain.authKey) else { return }
                        band.install(authKey: key, rpk: rpk) { installed = true }
                    }
                    .disabled(band.busy || !saved || bundledRpk == nil)
                    if let progress = band.progress {
                        ProgressView(value: progress)
                        Button("Huỷ cài đặt", role: .destructive) { band.cancel() }
                    }
                } header: {
                    setupStep("Cài app lên vòng", done: installed)
                } footer: {
                    Text(installationStatus)
                }

                Section {
                    Picker("Hướng bản đồ", selection: $orientation) {
                        Text("Theo hướng đi").tag(MapOrientation.headingUp)
                        Text("Cố định hướng Bắc").tag(MapOrientation.northUp)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Hiển thị bản đồ")
                } footer: {
                    Text(orientation == .headingUp
                         ? "Bản đồ xoay theo hướng đi, mũi tên vị trí ở gần đáy màn hình vòng."
                         : "Luôn giữ hướng Bắc ở trên, mũi tên vị trí ở giữa màn hình vòng.")
                }

                Section {
                    Button("Gửi thử lên vòng") {
                        guard let key = Keychain.load(Keychain.authKey) else { return }
                        band.sendOnce(authKey: key, payload: sampleFrame(for: orientation)) {
                            installed = true
                            testSent = true
                        }
                    }
                    .disabled(band.busy || !saved)
                    if let last = band.log.lines.last(where: { $0.source == .band }) {
                        Text(last.text).font(.footnote).foregroundStyle(last.error ? .red : .secondary)
                    }
                } header: {
                    setupStep("Gửi thử", done: testSent)
                } footer: {
                    Text(testSent ? "Đã gửi khung thử. Kiểm tra chỉ dẫn đã hiện trên vòng."
                                 : "Đóng hẳn Mi Fitness, gửi thử rồi kiểm tra màn hình vòng.")
                }

                Section("Chia sẻ điểm đến") {
                    DisclosureGroup("Bật trong bảng Chia sẻ") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("1. Trong Phím tắt, tạo phím tắt mới và bật Hiển thị trong bảng Chia sẻ.")
                            Text("2. Thêm tác vụ Mở điểm đến của \(appName). Đặt Nội dung chia sẻ thành Đầu vào phím tắt.")
                            Text("3. Trong Apple Maps hoặc Google Maps, chia sẻ địa điểm và chọn phím tắt vừa tạo.")
                            if let shortcuts = URL(string: "shortcuts://") {
                                Link("Mở Phím tắt", destination: shortcuts)
                            }
                        }
                        .font(.subheadline)
                    }
                }

                Section {
                    Text("Dữ liệu đường © OpenStreetMap contributors").font(.footnote)
                }
            }
            .navigationTitle("Cài đặt")
        }
    }

    private var keysStatus: String {
        switch (saved, vietmapSaved) {
        case (true, true): "Đã lưu AuthKey và khoá Vietmap."
        case (true, false): "Còn thiếu khoá Vietmap để tìm địa điểm và tuyến xe máy."
        case (false, true): "Còn thiếu AuthKey để kết nối vòng."
        case (false, false): "Cần AuthKey để kết nối vòng và khoá Vietmap để tìm tuyến."
        }
    }

    private var installationStatus: String {
        if installed { return "Đã có app Dẫn đường trên vòng." }
        if !saved { return "Lưu AuthKey trước khi cài app lên vòng." }
        if bundledRpk == nil { return "Bản iOS này chưa có gói .rpk. Có thể cài quick app bằng AstroBox trên Mac." }
        return "Đóng hẳn Mi Fitness trước khi cài. Nếu vòng đã có app Dẫn đường, có thể gửi thử ngay."
    }

    private func setupStep(_ title: String, done: Bool) -> some View {
        Label(title, systemImage: done ? "checkmark.circle" : "circle")
            .accessibilityValue(done ? "Đã xong" : "Chưa xong")
    }

    private func saveAuthKey() {
        guard BandLink(authKey: authDraft, appPackage: BandConnection.appPackage) != nil else {
            keyError = "AuthKey phải gồm đúng 32 ký tự hex."
            return
        }
        let changed = Keychain.load(Keychain.authKey) != authDraft
        guard Keychain.save(authDraft, as: Keychain.authKey) else {
            keyError = "Không lưu được AuthKey. Hãy thử lại."
            return
        }
        saved = true
        keyError = nil
        if changed {
            installed = false
            testSent = false
        }
    }
}
