import Navigator
import SwiftUI

struct RideCard: View {
    let message: BandMessage
    let band: BandConnection

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if let angle = message.a {
                    Image(systemName: "arrow.up")
                        .font(.largeTitle.weight(.heavy))
                        .rotationEffect(.degrees(Double(angle)))
                        .accessibilityHidden(true)
                }
                if let distance = message.d, !distance.isEmpty {
                    Text(distance).font(.largeTitle.bold()).monospacedDigit()
                }
            }
            Text(message.i).font(.title3.weight(.semibold))
            if let remaining = message.r { Text(remaining).foregroundStyle(.secondary) }
            bandStatus
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }

    @ViewBuilder private var bandStatus: some View {
        switch band.rideConnection {
        case .connecting:
            ProgressView("Đang kết nối với vòng…").font(.footnote)
        case .openingApp:
            ProgressView("Đang mở app trên vòng…").font(.footnote)
        case .sending:
            Label("Đang gửi chỉ dẫn lên vòng", systemImage: "antenna.radiowaves.left.and.right")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .paused(let reason):
            Text(reason).font(.subheadline)
            Button("Nối lại vòng", systemImage: "arrow.clockwise") { band.retry() }
                .buttonStyle(.borderedProminent)
        case nil:
            EmptyView()
        }
    }
}
