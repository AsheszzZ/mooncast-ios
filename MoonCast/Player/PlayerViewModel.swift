import Combine
import Foundation

struct PlayerResult {
    let mediaKey: String
    let positionSec: Double
    let durationSec: Double
    let episodeName: String
    let sessionId: String
    let previewDestroyed: Bool
}

struct EpisodeRow: Identifiable {
    let id: Int
    let title: String
    let subtitle: String
    let isCurrent: Bool
}

/// View state for the native player. Owned by `NativePlayerViewController`, observed by `PlayerOverlayView`.
final class PlayerViewModel: ObservableObject {
    static let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    @Published var title: String = ""
    @Published var episodeName: String = ""
    @Published var isPlaying: Bool = false
    @Published var isBuffering: Bool = false
    @Published var isLoading: Bool = true
    @Published var statusText: String = "正在解析播放地址…"
    @Published var errorMessage: String?
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var isSeeking: Bool = false
    @Published var controlsVisible: Bool = true
    @Published var speed: Double = 1.0
    @Published var streamLabel: String = ""
    @Published var showEpisodes: Bool = false
    @Published var episodeRows: [EpisodeRow] = []
    @Published var hasPrevious: Bool = false
    @Published var hasNext: Bool = false
    @Published var canShowEpisodeList: Bool = false
    @Published var qualityOptions: [QualityOption] = []
    @Published var currentQualityId: String = ""
    @Published var showQualityPicker: Bool = false
    @Published var isLandscape: Bool = false
    @Published var isSwitchingQuality: Bool = false

    var canShowQualityPicker: Bool { qualityOptions.count > 1 }

    var onClose: (() -> Void)?
    var onRetry: (() -> Void)?
    var onTogglePlay: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onSelectEpisode: ((Int) -> Void)?
    var onChangeSpeed: ((Double) -> Void)?
    var onSelectQuality: ((String) -> Void)?
    var onToggleFullscreen: (() -> Void)?
    var onUserInteraction: (() -> Void)?
    var onSurfaceTap: (() -> Void)?
}
