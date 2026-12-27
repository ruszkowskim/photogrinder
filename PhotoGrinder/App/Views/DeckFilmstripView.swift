import Photos
import SwiftUI
import UIKit

/// Horizontal scrollable filmstrip showing previous and upcoming photos in the active month.
struct DeckFilmstripView: View {
    let assetIDs: [String]
    let currentAssetID: String?
    let decisions: [String: SwipeDecision]
    let assetsByID: [String: PHAsset]
    let imageLoader: PhotoImageLoader
    let onSelect: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(assetIDs, id: \.self) { assetID in
                        FilmstripThumbnailCell(
                            asset: assetsByID[assetID],
                            isActive: assetID == currentAssetID,
                            decision: decisions[assetID],
                            imageLoader: imageLoader
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onSelect(assetID)
                        }
                        .id(assetID)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
            .frame(height: 62)
            .onAppear {
                if let currentAssetID {
                    proxy.scrollTo(currentAssetID, anchor: .center)
                }
            }
            .onChange(of: currentAssetID) { _, newID in
                guard let newID else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }
}

private struct FilmstripThumbnailCell: View {
    let asset: PHAsset?
    let isActive: Bool
    let decision: SwipeDecision?
    let imageLoader: PhotoImageLoader
    let onTap: () -> Void

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    private var cellSize: CGFloat {
        isActive ? 52 : 46
    }

    private var borderColor: Color {
        if isActive { return .white }
        switch decision {
        case .keep:
            return .green.opacity(0.75)
        case .trash:
            return .red.opacity(0.75)
        case nil:
            return .white.opacity(0.14)
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomTrailing) {
                Color(.tertiarySystemBackground)
                    .frame(width: cellSize, height: cellSize)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .clipped()

                if decision == .trash && !isActive {
                    Color.black.opacity(0.45)
                }

                if asset?.mediaType == .video {
                    VStack {
                        Spacer()
                        HStack {
                            Image(systemName: "video.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                                .padding(3)
                            Spacer()
                        }
                    }
                }

                if let decision {
                    Image(systemName: decision == .keep ? "checkmark.circle.fill" : "trash.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.white, decision == .keep ? .green : .red)
                        .padding(3)
                }
            }
            .frame(width: cellSize, height: cellSize)
            .clipShape(RoundedRectangle(cornerRadius: isActive ? 10 : 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: isActive ? 10 : 8, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isActive ? 2.5 : 1.2)
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isActive)
        }
        .buttonStyle(.plain)
        .onAppear(perform: loadThumbnail)
        .onDisappear {
            imageLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    private func loadThumbnail() {
        imageLoader.cancelRequest(requestID)
        guard let asset else { return }
        requestID = imageLoader.requestThumbnail(
            for: asset,
            targetSize: CGSize(width: 120, height: 120)
        ) { image in
            if let image {
                thumbnail = image
            }
        }
    }
}
