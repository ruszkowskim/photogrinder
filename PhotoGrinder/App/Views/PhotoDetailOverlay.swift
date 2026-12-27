import SwiftUI

struct PhotoDetailOverlay: View {
    let metadata: PhotoAssetMetadata

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                if let date = metadata.creationDate {
                    Text(Self.dateFormatter.string(from: date))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }

                HStack(spacing: 8) {
                    Text(metadata.resolutionLabel)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))

                    ForEach(metadata.badges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                LinearGradient(
                    colors: [.clear, .black.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }
}
