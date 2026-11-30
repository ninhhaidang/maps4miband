import AppIntents
import Foundation
import Observation

struct ReceiveDestinationIntent: AppIntent {
    static let title: LocalizedStringResource = "Mở điểm đến"
    static let description = IntentDescription("Mở liên kết từ Apple Maps hoặc Google Maps để xem tuyến xe máy.")
    static let openAppWhenRun = true
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Nội dung chia sẻ")
    var content: String

    static var parameterSummary: some ParameterSummary {
        Summary("Mở điểm đến từ \(\.$content)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let url = SharedMapsLink.url(in: content) else { throw SharedMapsLink.Failure.unsupported }
        DestinationInbox.shared.url = url
        return .result()
    }
}

@MainActor
@Observable
final class DestinationInbox {
    static let shared = DestinationInbox()
    var url: URL?
}
