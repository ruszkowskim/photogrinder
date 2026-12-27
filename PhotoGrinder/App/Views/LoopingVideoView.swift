import AVFoundation
import Photos
import SwiftUI
import UIKit

/// Muted, auto-looping video player for reviewing video assets without interrupting background audio.
struct LoopingVideoView: View {
    let asset: PHAsset
    let isActive: Bool

    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var isMuted = true
    @State private var isLoading = true
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID
    @State private var fallbackThumbnail: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black

            if let player, isActive {
                PlayerLayerContainer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let fallbackThumbnail {
                Image(uiImage: fallbackThumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if isLoading && isActive {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if isActive && player != nil {
                Button {
                    isMuted.toggle()
                    player?.isMuted = isMuted
                } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 66)
                .padding(.bottom, 14)
                .accessibilityLabel(isMuted ? "Unmute video" : "Mute video")
            }
        }
        .onAppear {
            loadFallbackThumbnail()
            if isActive {
                loadVideo()
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                if player == nil {
                    loadVideo()
                } else {
                    player?.play()
                }
            } else {
                player?.pause()
            }
        }
        .onChange(of: asset.localIdentifier) { _, _ in
            tearDownPlayer()
            loadFallbackThumbnail()
            if isActive {
                loadVideo()
            }
        }
        .onDisappear {
            tearDownPlayer()
        }
    }

    private func loadFallbackThumbnail() {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 720, height: 720),
            contentMode: .aspectFit,
            options: options
        ) { image, _ in
            Task { @MainActor in
                if let image {
                    fallbackThumbnail = image
                }
            }
        }
    }

    private func loadVideo() {
        cancelRequest()
        isLoading = true

        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)

        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = true

        let targetAssetID = asset.localIdentifier
        requestID = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { playerItem, _ in
            Task { @MainActor in
                guard asset.localIdentifier == targetAssetID, isActive else { return }
                isLoading = false
                guard let playerItem else { return }
                let queuePlayer = AVQueuePlayer()
                queuePlayer.isMuted = isMuted
                let playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: playerItem)
                self.player = queuePlayer
                self.looper = playerLooper
                queuePlayer.play()
            }
        }
    }

    private func cancelRequest() {
        if requestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    private func tearDownPlayer() {
        cancelRequest()
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        isLoading = false
    }
}

private struct PlayerLayerContainer: UIViewRepresentable {
    let player: AVQueuePlayer

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let view = PlayerContainerUIView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class PlayerContainerUIView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}
