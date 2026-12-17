import SwiftUI
import AVFoundation
import UIKit

/// 실제 다니엘 아바타 영상(daniel.mp4). 플레이어는 앱 전체에서 1개만 공유한다.
struct AvatarView: View {
    var size: CGFloat = 40
    private static let hasVideo = Bundle.main.url(forResource: "daniel", withExtension: "mp4") != nil

    var body: some View {
        Group {
            if Self.hasVideo {
                LoopingVideoView()
            } else {
                Image("Avatar").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .background(Color.black)
        .clipShape(Circle())
    }
}

@MainActor
private final class AvatarPlayerStore {
    static let shared = AvatarPlayerStore()
    let player: AVQueuePlayer?
    private let looper: AVPlayerLooper?

    private init() {
        guard let url = Bundle.main.url(forResource: "daniel", withExtension: "mp4") else {
            player = nil
            looper = nil
            return
        }
        let item = AVPlayerItem(url: url)
        let queue = AVQueuePlayer(playerItem: item)
        queue.isMuted = true
        queue.volume = 0
        queue.actionAtItemEnd = .none
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        queue.play()
    }

    func ensurePlaying() {
        if let player, player.timeControlStatus != .playing { player.play() }
    }
}

private struct LoopingVideoView: UIViewRepresentable {
    final class Coordinator { var layer: AVPlayerLayer? }

    final class PlayerView: UIView {
        var playerLayer: AVPlayerLayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer?.frame = bounds
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = PlayerView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        guard let player = AvatarPlayerStore.shared.player else { return view }
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        view.playerLayer = layer
        view.layer.addSublayer(layer)
        context.coordinator.layer = layer
        AvatarPlayerStore.shared.ensurePlaying()
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if context.coordinator.layer?.frame != uiView.bounds {
            context.coordinator.layer?.frame = uiView.bounds
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.layer?.removeFromSuperlayer()
        coordinator.layer = nil
    }
}
