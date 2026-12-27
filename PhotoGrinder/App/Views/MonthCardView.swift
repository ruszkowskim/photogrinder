import Photos
import SwiftUI
import UIKit

struct MonthCardView: View {
    let bucket: MonthBucket
    let coverAsset: PHAsset?
    let imageLoader: PhotoImageLoader

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(.tertiarySystemBackground)
                .frame(height: 164)
                .overlay {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
                .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.25), .black.opacity(0.84)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if bucket.isCompleted {
                        Label("Done", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.85), in: Capsule())
                    }
                    Spacer()
                    if bucket.trashedCount > 0 {
                        Label("\(bucket.trashedCount)", systemImage: "trash.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.9), in: Capsule())
                    }
                }

                Spacer()

                Text(bucket.yearMonth.shortMonthTitle())
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack {
                    Text(bucket.assetCount == 1 ? "1 photo" : "\(bucket.assetCount) photos")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    if bucket.reviewedCount > 0 && !bucket.isCompleted {
                        Text("\(bucket.remainingCount) left")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.24))
                            .frame(height: 4)
                        Capsule()
                            .fill(bucket.isCompleted ? Color.green : Color.indigo)
                            .frame(width: geo.size.width * bucket.progress, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        )
        .onAppear(perform: loadCover)
        .onChange(of: bucket.coverAssetID) { _, _ in
            loadCover()
        }
        .onDisappear {
            imageLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    private func loadCover() {
        imageLoader.cancelRequest(requestID)
        guard let coverAsset else {
            thumbnail = nil
            return
        }
        requestID = imageLoader.requestThumbnail(
            for: coverAsset,
            targetSize: CGSize(width: 420, height: 420)
        ) { image in
            if let image {
                thumbnail = image
            }
        }
    }
}
