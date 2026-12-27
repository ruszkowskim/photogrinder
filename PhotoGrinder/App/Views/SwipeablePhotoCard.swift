import Photos
import SwiftUI
import UIKit

struct SwipeablePhotoCard: View {
    let asset: PHAsset
    let isTopCard: Bool
    let targetSize: CGSize
    let imageLoader: PhotoImageLoader
    @Binding var programmaticSwipe: SwipeDecision?
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void

    @State private var image: UIImage?
    @State private var isDegraded = true
    @State private var downloadProgress: Double?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    @State private var dragOffset: CGSize = .zero
    @State private var hasTriggeredThresholdHaptic = false
    @State private var showMetadataOverlay = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0

    private let swipeThreshold: CGFloat = 110

    private var dragProgress: CGFloat {
        min(1.0, abs(dragOffset.width) / swipeThreshold)
    }

    private var borderGlowColor: Color {
        if dragOffset.width > 12 {
            return .green.opacity(Double(dragProgress) * 0.85)
        } else if dragOffset.width < -12 {
            return .red.opacity(Double(dragProgress) * 0.85)
        }
        return Color.white.opacity(0.12)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(.secondarySystemBackground))

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoomScale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .controlSize(.large)
            }

            if let progress = downloadProgress, isDegraded, progress < 1.0 {
                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 6) {
                            ProgressView(value: progress)
                                .frame(width: 44)
                            Image(systemName: "icloud.and.arrow.down")
                                .font(.caption2)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer()
                }
                .padding(14)
            }

            if showMetadataOverlay {
                PhotoDetailOverlay(metadata: PhotoAssetMetadata(asset: asset))
                    .transition(.opacity)
            }

            stampOverlay
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(borderGlowColor, lineWidth: abs(dragOffset.width) > 12 ? 3 : 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        .offset(x: dragOffset.width, y: dragOffset.height * 0.25)
        .rotationEffect(.degrees(Double(dragOffset.width) / 22.0))
        .gesture(dragGesture)
        .simultaneousGesture(magnificationGesture)
        .onTapGesture {
            guard isTopCard else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                showMetadataOverlay.toggle()
            }
        }
        .onAppear(perform: loadImage)
        .onChange(of: asset.localIdentifier) { _, _ in
            dragOffset = .zero
            zoomScale = 1.0
            lastZoomScale = 1.0
            showMetadataOverlay = false
            hasTriggeredThresholdHaptic = false
            loadImage()
        }
        .onChange(of: programmaticSwipe) { _, decision in
            guard isTopCard, let decision else { return }
            animateSwipeOff(decision: decision)
        }
        .onDisappear {
            imageLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    @ViewBuilder
    private var stampOverlay: some View {
        if dragOffset.width > 18 {
            VStack {
                HStack {
                    stampBadge(text: "KEEP", color: .green)
                        .opacity(Double(dragProgress))
                        .rotationEffect(.degrees(-12))
                    Spacer()
                }
                Spacer()
            }
            .padding(24)
        } else if dragOffset.width < -18 {
            VStack {
                HStack {
                    Spacer()
                    stampBadge(text: "TRASH", color: .red)
                        .opacity(Double(dragProgress))
                        .rotationEffect(.degrees(12))
                }
                Spacer()
            }
            .padding(24)
        }
    }

    private func stampBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.title.weight(.black))
            .tracking(2)
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(color, lineWidth: 3)
            )
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard isTopCard, zoomScale <= 1.02 else { return }
                dragOffset = value.translation
                let crossed = abs(value.translation.width) >= swipeThreshold
                if crossed && !hasTriggeredThresholdHaptic {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    hasTriggeredThresholdHaptic = true
                } else if !crossed {
                    hasTriggeredThresholdHaptic = false
                }
            }
            .onEnded { value in
                guard isTopCard, zoomScale <= 1.02 else { return }
                let width = value.translation.width
                let predicted = value.predictedEndTranslation.width

                if width > swipeThreshold || predicted > 180 {
                    animateSwipeOff(decision: .keep)
                } else if width < -swipeThreshold || predicted < -180 {
                    animateSwipeOff(decision: .trash)
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                }
                hasTriggeredThresholdHaptic = false
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard isTopCard else { return }
                zoomScale = min(4.0, max(1.0, lastZoomScale * value))
            }
            .onEnded { _ in
                if zoomScale < 1.08 {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        zoomScale = 1.0
                    }
                    lastZoomScale = 1.0
                } else {
                    lastZoomScale = zoomScale
                }
            }
    }

    private func animateSwipeOff(decision: SwipeDecision) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let targetX: CGFloat = decision == .keep ? 620 : -620
        withAnimation(.easeOut(duration: 0.22)) {
            dragOffset = CGSize(width: targetX, height: 32)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            dragOffset = .zero
            switch decision {
            case .keep:
                onSwipeRight()
            case .trash:
                onSwipeLeft()
            }
        }
    }

    private func loadImage() {
        imageLoader.cancelRequest(requestID)
        image = nil
        isDegraded = true
        downloadProgress = nil

        requestID = imageLoader.requestCardImage(
            for: asset,
            targetSize: targetSize,
            onProgress: { progress in
                downloadProgress = progress
            },
            onImage: { loadedImage, degraded in
                image = loadedImage
                isDegraded = degraded
                if !degraded {
                    downloadProgress = nil
                }
            }
        )
    }
}
