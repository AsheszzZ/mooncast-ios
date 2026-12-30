import AVFoundation
import Combine
import SwiftUI
import UIKit

/// UIView backed by AVPlayerLayer.
final class VideoSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }

    var player: AVPlayer? {
        get { playerLayer.player }
        set { playerLayer.player = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = UIColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }
}

enum PlayerSetupError: LocalizedError {
    case noStream(String)

    var errorDescription: String? {
        switch self {
        case .noStream(let message):
            return message
        }
    }
}

/// Native AVPlayer-based player. Resolves the stream through the MoonCast API (same endpoints and
/// preview-session flow as the official Android player), prefers server HLS transcodes, reports
/// watch history, keeps preview sessions alive and notifies the web shell when closed.
final class NativePlayerViewController: UIViewController {
    private let payload: PlayerPayload
    private let api: MoonCastAPI
    private let origin: String

    var onFinish: ((PlayerResult) -> Void)?

    private let model = PlayerViewModel()
    private let surfaceView = VideoSurfaceView()
    private var overlayHost: UIHostingController<PlayerOverlayView>?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var itemStatusCancellable: AnyCancellable?
    private var timeControlCancellable: AnyCancellable?
    private var itemEndObserver: NSObjectProtocol?
    private var itemFailObserver: NSObjectProtocol?
    private var heartbeatTimer: Timer?
    private var hideControlsWorkItem: DispatchWorkItem?

    private var episodes: [PlayerEpisode] = []
    private var currentIndex: Int = 0
    private var currentResolvedFid: String = ""
    private var currentEpisodeName: String = ""
    private var currentShareFid: String = ""
    private var activeSessionId: String = ""
    private var selectedQualityId: String?
    private var allowedOrientations: UIInterfaceOrientationMask = .allButUpsideDown

    private var resumePosition: Double = 0
    private var pendingSeekAfterReady: Double = 0
    private var lastKnownPosition: Double = 0
    private var loadGeneration: Int = 0
    private var didBecomeReadyForCurrentItem = false
    private var isFinishing = false
    private var lastHistoryPush = Date.distantPast

    init(payload: PlayerPayload, api: MoonCastAPI, origin: String) {
        self.payload = payload
        self.api = api
        self.origin = origin
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
        self.modalPresentationCapturesStatusBarAppearance = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { allowedOrientations }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        episodes = payload.episodes
        currentIndex = payload.currentIndex
        resumePosition = max(0, payload.resumeSec)
        activeSessionId = payload.sessionId

        if episodes.isEmpty {
            var single = PlayerEpisode()
            single.fid = payload.fid
            single.name = payload.title
            single.fileName = payload.title
            episodes = [single]
            currentIndex = 0
        }
        if !(0..<episodes.count).contains(currentIndex) {
            currentIndex = 0
        }

        setupViews()
        bindModel()
        configureAudioSession()
        startPreviewHeartbeatIfNeeded()

        model.title = payload.title
        model.speed = 1.0
        startEpisode(index: currentIndex, resumeSec: resumePosition)

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOrientationChanged),
            name: UIDevice.orientationDidChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: UIDevice.orientationDidChangeNotification, object: nil)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    private func setupViews() {
        surfaceView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(surfaceView)

        let overlay = PlayerOverlayView(model: model)
        let host = UIHostingController(rootView: overlay)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        overlayHost = host

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        host.view.addGestureRecognizer(doubleTap)

        NSLayoutConstraint.activate([
            surfaceView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            surfaceView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            surfaceView.topAnchor.constraint(equalTo: view.topAnchor),
            surfaceView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func bindModel() {
        model.onClose = { [weak self] in self?.finishAndDismiss() }
        model.onRetry = { [weak self] in self?.retryCurrentEpisode() }
        model.onTogglePlay = { [weak self] in self?.togglePlayPause() }
        model.onSeek = { [weak self] target in self?.seek(to: target) }
        model.onPrevious = { [weak self] in self?.switchEpisode(by: -1) }
        model.onNext = { [weak self] in self?.switchEpisode(by: 1) }
        model.onSelectEpisode = { [weak self] index in self?.selectEpisode(index) }
        model.onChangeSpeed = { [weak self] rate in self?.changeSpeed(rate) }
        model.onSelectQuality = { [weak self] qualityId in self?.selectQuality(qualityId) }
        model.onToggleFullscreen = { [weak self] in self?.toggleFullscreen() }
        model.onUserInteraction = { [weak self] in self?.resetAutoHide() }
        model.onSurfaceTap = { [weak self] in self?.handleSurfaceTap() }
        updateOrientationState()
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            DiagnosticLog.shared.warn("player", "audio session error: \(error.localizedDescription)")
        }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    // MARK: - Episode loading

    private func startPreviewHeartbeatIfNeeded() {
        guard payload.mode == "preview", heartbeatTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let sid = self.activeSessionId.nonEmpty ?? self.payload.sessionId.nonEmpty
                if let sid = sid, !sid.isEmpty {
                    await self.api.heartbeatPreview(sessionId: sid)
                }
            }
        }
        heartbeatTimer = timer
    }

    private func startEpisode(index: Int, resumeSec: Double) {
        guard (0..<episodes.count).contains(index) else {
            showError("没有可播放的剧集")
            return
        }
        currentIndex = index
        loadGeneration += 1
        let generation = loadGeneration
        let episode = episodes[index]

        currentEpisodeName = episode.displayName
        currentShareFid = episode.shareFid
        resumePosition = max(0, resumeSec)
        pendingSeekAfterReady = resumePosition
        didBecomeReadyForCurrentItem = false
        lastHistoryPush = Date.distantPast
        lastKnownPosition = 0

        teardownPlayerItem()
        resetControls(for: episode)

        DiagnosticLog.shared.info(
            "player",
            "startEpisode gen=\(generation) idx=\(index) mode=\(payload.mode) fid=\(episode.fid) shareFid=\(episode.shareFid) resume=\(resumeSec)"
        )

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let resolved = try await self.resolvePlay(for: episode)
                guard self.loadGeneration == generation else { return }
                self.currentResolvedFid = resolved.fid
                self.currentEpisodeName = episode.displayName
                self.currentShareFid = episode.shareFid
                let options = StreamResolver.availableQualities(from: resolved.info, origin: self.origin)
                guard !options.isEmpty else {
                    self.showError(StreamResolver.unsupportedHint(for: resolved.info))
                    return
                }
                let chosen = self.selectedQualityId.flatMap { id in options.first { $0.id == id } }
                    ?? StreamResolver.selectInitial(
                        options: options,
                        info: resolved.info,
                        preferredQuality: AppSettings.shared.preferredQuality
                    )
                guard let quality = chosen else {
                    self.showError(StreamResolver.unsupportedHint(for: resolved.info))
                    return
                }
                guard self.loadGeneration == generation else { return }
                self.model.qualityOptions = options
                self.model.currentQualityId = quality.id
                self.beginPlayback(with: quality.stream)
            } catch is CancellationError {
                return
            } catch {
                guard self.loadGeneration == generation else { return }
                self.showError(Self.describe(error))
            }
        }
    }

    /// Mirrors the Android player's resolution strategy:
    /// library/room: resolve by fid (or room endpoint); preview: reuse / rebuild the preview session by share fid.
    private func resolvePlay(for episode: PlayerEpisode) async throws -> (info: PlayInfo, fid: String) {
        let rawFid = episode.fid.trimmingCharacters(in: .whitespacesAndNewlines)
        let shareFid = episode.shareFid.trimmingCharacters(in: .whitespacesAndNewlines)
        let shareUrl = payload.shareUrl
        let fileName = episode.fileName.nonEmpty ?? episode.displayName

        if payload.mode == "room", let roomId = payload.roomId.nonEmpty {
            let episodeId = episode.episodeId != 0 ? episode.episodeId : payload.episodeId
            let info = try await api.resolveRoomPlay(roomId: roomId, episodeId: episodeId)
            return (info, info.fileId?.nonEmpty ?? rawFid)
        }

        // 1) Direct file id.
        if !rawFid.isEmpty {
            do {
                let info = try await api.resolvePlay(fid: rawFid)
                if StreamResolver.hasAnyStream(info) || (shareFid.isEmpty && shareUrl.nonEmpty == nil) {
                    return (info, info.fileId?.nonEmpty ?? rawFid)
                }
            } catch {
                DiagnosticLog.shared.warn("player", "resolvePlay(\(rawFid)) failed: \(error.localizedDescription)")
                if shareFid.isEmpty && shareUrl.nonEmpty == nil {
                    throw error
                }
            }
        }

        // 2) Share preview flow.
        if !activeSessionId.isEmpty {
            do {
                let prep = try await api.switchShareFile(
                    sessionId: activeSessionId,
                    shareFid: shareFid.isEmpty ? rawFid : shareFid,
                    fileName: fileName
                )
                return try await finishPreview(prep, fallbackFid: rawFid)
            } catch {
                DiagnosticLog.shared.warn("player", "switchShareFile failed: \(error.localizedDescription)")
            }
        }
        if let url = shareUrl.nonEmpty {
            let mediaType = episodes.count > 1 ? "tv" : "movie"
            let targetShareFid = shareFid.isEmpty ? rawFid : shareFid
            let fileIds: [String] = targetShareFid.isEmpty ? [] : [targetShareFid]
            let prep = try await api.preparePreview(
                shareUrl: url,
                sharePwd: payload.sharePwd,
                titleHint: payload.title,
                mediaType: mediaType,
                fileIds: fileIds,
                timeout: 90
            )
            return try await finishPreview(prep, fallbackFid: rawFid)
        }

        // 3) Last attempt with the raw fid so the caller gets the server's error message.
        if !rawFid.isEmpty {
            let info = try await api.resolvePlay(fid: rawFid)
            return (info, info.fileId?.nonEmpty ?? rawFid)
        }
        throw PlayerSetupError.noStream("没有可播放的文件")
    }

    private func finishPreview(_ prep: PreparePreviewResponse, fallbackFid: String) async throws -> (info: PlayInfo, fid: String) {
        if let sid = prep.session?.id?.nonEmpty {
            activeSessionId = sid
        }
        guard let play = prep.play else {
            throw PlayerSetupError.noStream("预览会话没有返回播放信息")
        }
        let fid = play.fileId?.nonEmpty ?? prep.session?.primaryFid?.nonEmpty ?? fallbackFid
        if StreamResolver.hasAnyStream(play) {
            return (play, fid)
        }
        if !fid.isEmpty {
            do {
                let info = try await api.resolvePlay(fid: fid)
                if StreamResolver.hasAnyStream(info) {
                    return (info, fid)
                }
            } catch {
                DiagnosticLog.shared.warn("player", "resolvePlay after preview failed: \(error.localizedDescription)")
            }
        }
        return (play, fid)
    }

    private func resetControls(for episode: PlayerEpisode) {
        model.isLoading = true
        model.statusText = episode.fid.nonEmpty != nil ? "正在解析播放地址…" : "正在准备分享会话…"
        model.errorMessage = nil
        model.isBuffering = true
        model.isPlaying = false
        model.position = 0
        model.duration = 0
        model.isSeeking = false
        model.streamLabel = ""
        model.qualityOptions = []
        model.currentQualityId = ""
        model.isSwitchingQuality = false
        model.episodeName = episode.displayName
        model.episodeRows = makeEpisodeRows()
        model.hasPrevious = currentIndex > 0
        model.hasNext = currentIndex + 1 < episodes.count
        model.canShowEpisodeList = episodes.count > 1
        model.controlsVisible = true
        model.showEpisodes = false
        model.showQualityPicker = false
        cancelAutoHide()
    }

    private func makeEpisodeRows() -> [EpisodeRow] {
        var rows: [EpisodeRow] = []
        for (index, ep) in episodes.enumerated() {
            let title = ep.displayName
            var subtitle = ""
            if let file = ep.fileName.nonEmpty, file != title {
                subtitle = file
            }
            rows.append(EpisodeRow(id: index, title: title, subtitle: subtitle, isCurrent: index == currentIndex))
        }
        return rows
    }

    private func retryCurrentEpisode() {
        let resume = model.position > 3 ? model.position : resumePosition
        startEpisode(index: currentIndex, resumeSec: resume)
    }

    // MARK: - AVPlayer setup

    private func beginPlayback(with stream: ResolvedStream, isQualitySwitch: Bool = false) {
        teardownPlayerItem()
        timeControlCancellable?.cancel()
        timeControlCancellable = nil
        didBecomeReadyForCurrentItem = false
        DiagnosticLog.shared.info(
            "player",
            "stream kind=\(stream.isHLS ? "hls" : "direct") label=\(stream.label) host=\(stream.url.host ?? "-")"
        )
        let asset: AVURLAsset
        if stream.headers.isEmpty {
            asset = AVURLAsset(url: stream.url)
        } else {
            asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        }
        let item = AVPlayerItem(asset: asset)

        if let existing = player {
            existing.replaceCurrentItem(with: item)
        } else {
            let created = AVPlayer(playerItem: item)
            created.automaticallyWaitsToMinimizeStalling = true
            player = created
            surfaceView.player = created
        }

        model.isLoading = false
        model.statusText = ""
        model.isBuffering = true
        model.errorMessage = nil
        model.isSwitchingQuality = isQualitySwitch
        model.streamLabel = stream.label
        if !isQualitySwitch {
            model.duration = 0
            model.position = 0
        }
        model.controlsVisible = true

        observe(item: item)
        observeTimeControl()
        addTimeObserverIfNeeded()
    }

    private func observe(item: AVPlayerItem) {
        itemStatusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self = self else { return }
                switch status {
                case .readyToPlay:
                    self.handleItemReady()
                case .failed:
                    let reason = item?.error?.localizedDescription ?? "未知错误"
                    self.showError("无法播放该视频流：\(reason)")
                default:
                    break
                }
            }

        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.handlePlaybackEnded()
        }

        itemFailObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self?.showError("播放中断：\(error?.localizedDescription ?? "未知错误")")
        }
    }

    private func observeTimeControl() {
        guard let player = player else { return }
        timeControlCancellable = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self = self else { return }
                switch status {
                case .playing:
                    self.model.isPlaying = true
                    self.model.isBuffering = false
                    self.scheduleAutoHide()
                case .waitingToPlayAtSpecifiedRate:
                    self.model.isBuffering = true
                case .paused:
                    self.model.isPlaying = false
                    self.model.controlsVisible = true
                    self.cancelAutoHide()
                @unknown default:
                    break
                }
            }
    }

    private func addTimeObserverIfNeeded() {
        guard timeObserver == nil, let player = player else { return }
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.handlePeriodicTick(time)
        }
    }

    private func handlePeriodicTick(_ time: CMTime) {
        guard let player = player else { return }
        let current = time.seconds
        if current.isFinite && current >= 0 {
            if !model.isSeeking {
                model.position = current
            }
            lastKnownPosition = current
        }
        let duration = player.currentItem?.duration.seconds ?? 0
        if duration.isFinite && duration > 0 {
            model.duration = duration
        }
        maybePushHistory()
    }

    private func handleItemReady() {
        guard !didBecomeReadyForCurrentItem else { return }
        didBecomeReadyForCurrentItem = true

        if let duration = player?.currentItem?.duration.seconds, duration.isFinite && duration > 0 {
            model.duration = duration
        }
        model.isBuffering = false

        let target = pendingSeekAfterReady
        let durationKnown = model.duration.isFinite && model.duration > 0
        if target > 3 && (!durationKnown || target < model.duration - 5) {
            let cm = CMTime(seconds: target, preferredTimescale: 600)
            player?.seek(
                to: cm,
                toleranceBefore: .zero,
                toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600)
            ) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.model.position = target
                    self.lastKnownPosition = target
                    self.startPlayback()
                }
            }
        } else {
            startPlayback()
        }
    }

    private func startPlayback() {
        guard let player = player else { return }
        model.isSwitchingQuality = false
        player.playImmediately(atRate: Float(model.speed))
        scheduleAutoHide()
    }

    private func teardownPlayerItem() {
        itemStatusCancellable?.cancel()
        itemStatusCancellable = nil
        if let observer = itemEndObserver {
            NotificationCenter.default.removeObserver(observer)
            itemEndObserver = nil
        }
        if let observer = itemFailObserver {
            NotificationCenter.default.removeObserver(observer)
            itemFailObserver = nil
        }
        player?.pause()
    }

    private func teardownAll() {
        if let observer = timeObserver, let player = player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        timeControlCancellable?.cancel()
        timeControlCancellable = nil
        teardownPlayerItem()
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        cancelAutoHide()
        player?.replaceCurrentItem(with: nil)
        surfaceView.player = nil
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Transport controls

    private func handleSurfaceTap() {
        guard model.errorMessage == nil, !model.isLoading else { return }
        if model.controlsVisible {
            model.controlsVisible = false
            cancelAutoHide()
        } else {
            model.controlsVisible = true
            scheduleAutoHide()
        }
    }

    private func resetAutoHide() {
        model.controlsVisible = true
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        cancelAutoHide()
        guard model.isPlaying, model.errorMessage == nil, !model.isLoading else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.model.isPlaying && self.model.errorMessage == nil && !self.model.showEpisodes {
                self.model.controlsVisible = false
            }
        }
        hideControlsWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }

    private func cancelAutoHide() {
        hideControlsWorkItem?.cancel()
        hideControlsWorkItem = nil
    }

    private func togglePlayPause() {
        guard let player = player else { return }
        if model.errorMessage != nil {
            retryCurrentEpisode()
            return
        }
        if player.timeControlStatus == .paused {
            if let duration = player.currentItem?.duration.seconds,
               duration.isFinite, duration > 0,
               model.position >= duration - 0.6 {
                player.seek(to: .zero) { _ in }
                model.position = 0
                lastKnownPosition = 0
            }
            player.playImmediately(atRate: Float(model.speed))
            scheduleAutoHide()
        } else {
            player.pause()
            model.controlsVisible = true
            cancelAutoHide()
        }
    }

    private func seek(to seconds: Double) {
        guard let player = player else { return }
        let upper = model.duration > 0 ? model.duration : seconds
        let clamped = max(0, min(seconds, upper))
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(
            to: cm,
            toleranceBefore: .zero,
            toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)
        ) { finished in
            if finished {
                DispatchQueue.main.async { [weak self] in
                    self?.model.position = clamped
                    self?.lastKnownPosition = clamped
                }
            }
        }
        model.position = clamped
        lastKnownPosition = clamped
        lastHistoryPush = .distantPast
        resetAutoHide()
    }

    private func changeSpeed(_ rate: Double) {
        model.speed = rate
        if let player = player, player.timeControlStatus != .paused {
            player.rate = Float(rate)
        }
        resetAutoHide()
    }

    /// Mirrors Android's `switchQuality(url, qualityKey)`: keep the current position and speed,
    /// replace the AVPlayerItem with the newly selected resolution and resume from the same time.
    private func selectQuality(_ qualityId: String) {
        guard let option = model.qualityOptions.first(where: { $0.id == qualityId }),
              qualityId != model.currentQualityId,
              !isFinishing else { return }
        let current = player?.currentItem?.currentTime().seconds ?? model.position
        let resume = current.isFinite && current >= 0 ? current : 0
        selectedQualityId = qualityId
        model.currentQualityId = qualityId
        pendingSeekAfterReady = resume
        lastKnownPosition = resume
        model.isSeeking = false
        model.isSwitchingQuality = true
        resetAutoHide()
        beginPlayback(with: option.stream, isQualitySwitch: true)
    }

    // MARK: - Fullscreen / orientation

    @objc private func handleDoubleTap() {
        guard model.errorMessage == nil, !model.isLoading else { return }
        toggleFullscreen()
        model.controlsVisible = true
        scheduleAutoHide()
    }

    @objc private func handleOrientationChanged() {
        DispatchQueue.main.async { [weak self] in self?.updateOrientationState() }
    }

    private func updateOrientationState() {
        let scene = view.window?.windowScene
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let landscape = scene?.interfaceOrientation.isLandscape
            ?? UIDevice.current.orientation.isLandscape
        model.isLandscape = landscape
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.updateOrientationState()
        }, completion: { [weak self] _ in
            self?.updateOrientationState()
        })
    }

    /// Mirrors Android `MoonCastPlayerActivity.onRotate()`:
    /// toggles between sensor portrait and sensor landscape.
    private func toggleFullscreen() {
        let goLandscape = !model.isLandscape
        let target: UIInterfaceOrientationMask = goLandscape ? .landscape : .portrait
        allowedOrientations = target
        setNeedsUpdateOfSupportedInterfaceOrientations()
        // Immediate visual feedback on the button, corrected once the system confirms rotation.
        model.isLandscape = goLandscape

        let requestRotation = { [weak self] in
            guard let self = self else { return }
            let scene = self.view.window?.windowScene
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard let scene = scene else { return }
            if #available(iOS 16.0, *) {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { error in
                    DiagnosticLog.shared.warn(
                        "player",
                        "requestGeometryUpdate(\(goLandscape ? "landscape" : "portrait")) failed: \(error.localizedDescription)"
                    )
                    DispatchQueue.main.async { [weak self] in self?.updateOrientationState() }
                }
            }
        }
        requestRotation()

        // Some container environments ignore the first geometry request during a transition.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self = self, !self.isFinishing else { return }
            self.updateOrientationState()
            let scene = self.view.window?.windowScene
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            if let scene = scene, scene.interfaceOrientation.isLandscape != goLandscape {
                DiagnosticLog.shared.info("player", "retry requestGeometryUpdate -> \(goLandscape ? "landscape" : "portrait")")
                requestRotation()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self = self, !self.isFinishing else { return }
            self.updateOrientationState()
        }
        resetAutoHide()
    }

    private func switchEpisode(by delta: Int) {
        let target = currentIndex + delta
        guard (0..<episodes.count).contains(target) else { return }
        selectEpisode(target)
    }

    private func selectEpisode(_ index: Int) {
        model.showEpisodes = false
        guard (0..<episodes.count).contains(index), index != currentIndex else { return }
        let previous = makeCurrentSnapshot()
        startEpisode(index: index, resumeSec: 0)
        pushSnapshot(previous)
    }

    // MARK: - Watch history

    private struct HistorySnapshot {
        var mediaKey: String
        var title: String
        var fid: String
        var episodeName: String
        var position: Double
        var duration: Double
        var posterPath: String
        var shareUrl: String
        var sharePwd: String
        var shareFid: String
    }

    private func makeCurrentSnapshot() -> HistorySnapshot {
        let position = model.isSeeking ? lastKnownPosition : max(model.position, 0)
        return HistorySnapshot(
            mediaKey: payload.mediaKey,
            title: payload.title,
            fid: currentResolvedFid.isEmpty ? (episodes.indices.contains(currentIndex) ? episodes[currentIndex].fid : payload.fid) : currentResolvedFid,
            episodeName: currentEpisodeName.isEmpty ? payload.title : currentEpisodeName,
            position: position,
            duration: model.duration,
            posterPath: payload.posterPath,
            shareUrl: payload.shareUrl,
            sharePwd: payload.sharePwd,
            shareFid: currentShareFid.isEmpty ? (episodes.indices.contains(currentIndex) ? episodes[currentIndex].shareFid : "") : currentShareFid
        )
    }

    private func makeEndedSnapshot() -> HistorySnapshot {
        var snapshot = makeCurrentSnapshot()
        let ended = snapshot.duration > 0 ? snapshot.duration : max(lastKnownPosition, snapshot.position)
        snapshot.position = ended
        snapshot.duration = max(snapshot.duration, ended)
        return snapshot
    }

    private func maybePushHistory() {
        guard payload.mediaKey.nonEmpty != nil else { return }
        let now = Date()
        guard now.timeIntervalSince(lastHistoryPush) >= 10 else { return }
        guard model.position > 0 else { return }
        lastHistoryPush = now
        pushSnapshot(makeCurrentSnapshot())
    }

    private func pushSnapshot(_ snapshot: HistorySnapshot) {
        guard snapshot.mediaKey.nonEmpty != nil, snapshot.position > 0 else { return }
        let api = self.api
        Task { @MainActor in
            await api.upsertHistory(
                mediaKey: snapshot.mediaKey,
                title: snapshot.title,
                quarkFid: snapshot.fid,
                episodeName: snapshot.episodeName,
                positionSec: snapshot.position,
                durationSec: snapshot.duration,
                posterPath: snapshot.posterPath,
                shareUrl: snapshot.shareUrl,
                sharePwd: snapshot.sharePwd,
                shareFid: snapshot.shareFid
            )
        }
    }

    private func handlePlaybackEnded() {
        pushSnapshot(makeEndedSnapshot())
        lastHistoryPush = Date()
        if currentIndex + 1 < episodes.count {
            startEpisode(index: currentIndex + 1, resumeSec: 0)
        } else {
            model.isPlaying = false
            model.controlsVisible = true
            cancelAutoHide()
        }
    }

    // MARK: - Errors

    private func showError(_ message: String) {
        DiagnosticLog.shared.error("player", message)
        model.isLoading = false
        model.isBuffering = false
        model.isSwitchingQuality = false
        model.isPlaying = false
        model.errorMessage = message
        model.controlsVisible = true
        cancelAutoHide()
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            return description
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return "网络请求失败：\(nsError.localizedDescription)"
        }
        return error.localizedDescription
    }

    // MARK: - Dismiss & callback

    private func finishAndDismiss() {
        guard !isFinishing else { return }
        isFinishing = true
        loadGeneration += 1
        cancelAutoHide()
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil

        let snapshot = makeCurrentSnapshot()
        let sessionId = activeSessionId.nonEmpty ?? payload.sessionId
        let shouldDestroyPreview = payload.mode == "preview" && payload.mediaId <= 0 && sessionId.nonEmpty != nil
        let episodeName = currentEpisodeName
        let mediaKey = payload.mediaKey

        teardownPlayerItem()
        teardownAll()

        let wasLandscape = model.isLandscape
        model.isLandscape = false

        let api = self.api
        let finish = self.onFinish
        let finishWork: () -> Void = {
            Task { @MainActor in
                if snapshot.position > 0, snapshot.mediaKey.nonEmpty != nil {
                    await api.upsertHistory(
                        mediaKey: snapshot.mediaKey,
                        title: snapshot.title,
                        quarkFid: snapshot.fid,
                        episodeName: snapshot.episodeName,
                        positionSec: snapshot.position,
                        durationSec: snapshot.duration,
                        posterPath: snapshot.posterPath,
                        shareUrl: snapshot.shareUrl,
                        sharePwd: snapshot.sharePwd,
                        shareFid: snapshot.shareFid
                    )
                }
                var destroyed = false
                if shouldDestroyPreview, let sid = sessionId.nonEmpty {
                    destroyed = await api.destroyPreview(sessionId: sid)
                }
                let result = PlayerResult(
                    mediaKey: mediaKey,
                    positionSec: snapshot.position,
                    durationSec: snapshot.duration,
                    episodeName: episodeName,
                    sessionId: sessionId,
                    previewDestroyed: destroyed
                )
                finish?(result)
            }
        }

        dismiss(animated: true) {
            if wasLandscape {
                let scene = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }.first
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
            finishWork()
        }
    }
}
