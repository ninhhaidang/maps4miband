import SwiftUI

struct LogView: View {
    let log: Log
    @State private var source: Log.Source?
    @State private var errorsOnly = false
    @State private var query = ""
    @State private var copied = false
    @State private var confirmingClear = false

    var body: some View {
        NavigationStack {
            Group {
                if log.lines.isEmpty {
                    ContentUnavailableView {
                        Label("Chưa có nhật ký", systemImage: "list.bullet.rectangle")
                    } description: {
                        Text("Các sự kiện kết nối vòng, GPS và dẫn đường sẽ xuất hiện ở đây.")
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                } else {
                    entries
                        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                                    prompt: "Tìm trong nhật ký")
                }
            }
            .navigationTitle("Nhật ký")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu("Lọc", systemImage: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                        Picker("Nguồn", selection: $source) {
                            Text("Tất cả").tag(Log.Source?.none)
                            ForEach(Log.Source.allCases) { Text($0.rawValue).tag(Log.Source?.some($0)) }
                        }
                        Toggle("Chỉ lỗi", systemImage: "exclamationmark.circle", isOn: $errorsOnly)
                    }
                    .labelStyle(.iconOnly)
                    .disabled(log.lines.isEmpty)

                    Button(copied ? "Đã sao chép" : "Sao chép tất cả", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = log.report()
                        copied = true
                    }
                    .labelStyle(.iconOnly)
                    .disabled(log.lines.isEmpty)
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { copied = false }
                    }

                    if let folder = log.file?.deletingLastPathComponent() {
                        // Every kept launch, newest first: a ride iOS killed is in an earlier file than this launch's.
                        // AirDrop them to the Mac when there's no cable.
                        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                            .filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
                        ShareLink("Chia sẻ file nhật ký", items: files)
                            .labelStyle(.iconOnly)
                    }

                    Button("Xoá nhật ký", systemImage: "trash") { confirmingClear = true }
                        .labelStyle(.iconOnly)
                        .disabled(log.lines.isEmpty)
                        .confirmationDialog("Xoá toàn bộ nhật ký?", isPresented: $confirmingClear, titleVisibility: .visible) {
                            Button("Xoá nhật ký", role: .destructive) {
                                log.clear()
                                resetFilters()
                            }
                        } message: {
                            Text("Chỉ xoá khỏi màn hình này, file nhật ký vẫn còn.")
                        }
                }
            }
        }
    }

    private var entries: some View {
        let shown = log.recent(source: source, errorsOnly: errorsOnly, matching: query)
        return List(shown) { line in
            row(line)
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            .contextMenu {
                Button("Sao chép bản ghi", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = line.formatted
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView {
                    Label("Không có kết quả", systemImage: "line.3.horizontal.decrease")
                } description: {
                    Text("Thử từ khoá khác hoặc đổi bộ lọc.")
                } actions: {
                    Button("Đặt lại bộ lọc", action: resetFilters)
                }
            }
        }
    }

    /// One console line: full raw text, nothing summarised, so it reads the same as the copied report.
    private func row(_ line: Log.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(Log.clock.string(from: line.time))
                Text(line.source.rawValue).foregroundStyle(line.source.tint)
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            Text(line.text)
                .font(.caption.monospaced())
                .foregroundStyle(line.error ? Color.red : .primary)
        }
        .accessibilityElement(children: .combine)
    }

    private var filtered: Bool { source != nil || errorsOnly }

    private func resetFilters() {
        query = ""
        source = nil
        errorsOnly = false
    }
}

private extension Log.Source {
    var tint: Color {
        switch self {
        case .app: .gray
        case .band: .indigo
        case .nav: .blue
        case .gps: .teal
        case .vietmap: .orange
        }
    }
}

#Preview("Có bản ghi") {
    let log = Log()
    log.add(.band, "Đã xác thực với vòng.")
    log.add(.gps, "21.000000,105.800000 ±5 m, cách đây 0.3 s")
    log.add(.nav, #"{"d":"160 m","i":"Rẽ trái vào Phố Tôn Đức Thắng"}"#)
    log.add(.vietmap, "Lỗi: HTTP 401, 0.25 s  https://maps.vietmap.vn/api/route/v4")
    return LogView(log: log)
}

#Preview("Chưa có bản ghi") {
    LogView(log: Log())
}
