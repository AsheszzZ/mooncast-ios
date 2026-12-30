import SwiftUI

/// Custom playback overlay modelled on the official Android mobile player:
/// top bar (close / title / quality / 选集), center loading & error states,
/// bottom transport bar (seek, prev / play / next, speed, fullscreen / rotate).
struct PlayerOverlayView: View {
    @ObservedObject var model: PlayerViewModel
    @State private var dragging = false
    @State private var dragValue: Double = 0

    var body: some View {
        ZStack {
            GeometryReader { geo in
                chrome(insets: geo.safeAreaInsets)
            }
            centerState
        }
        .foregroundColor(.white)
        .contentShape(Rectangle())
        .onTapGesture {
            model.onSurfaceTap?()
        }
        .sheet(isPresented: $model.showEpisodes) {
            episodeSheet
        }
        .sheet(isPresented: $model.showQualityPicker) {
            qualitySheet
        }
    }

    // MARK: - Chrome (top bar + bottom bar + gradients)

    private var chromeOpacity: Double {
        (model.controlsVisible || model.isLoading || model.errorMessage != nil || !model.isPlaying || model.isSwitchingQuality) ? 1.0 : 0.0
    }

    private func chrome(insets: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            topBar(insets: insets)
            Spacer(minLength: 0)
            bottomBar(insets: insets)
        }
        .background(
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.72), Color.black.opacity(0.0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [Color.black.opacity(0.0), Color.black.opacity(0.84)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 200)
            }
        )
        .opacity(chromeOpacity)
        .allowsHitTesting(model.controlsVisible || model.isLoading || model.errorMessage != nil || model.isSwitchingQuality)
        .animation(.easeInOut(duration: 0.2), value: model.controlsVisible)
    }

    private func topBar(insets: EdgeInsets) -> some View {
        HStack(alignment: .center, spacing: 10) {
            glassButton(systemName: "xmark") {
                model.onClose?()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title.isEmpty ? "月映" : model.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if !model.episodeName.isEmpty && model.episodeName != model.title {
                    Text(model.episodeName)
                        .font(.system(size: 11.5))
                        .foregroundColor(Color.white.opacity(0.72))
                        .lineLimit(1)
                }
                if !model.streamLabel.isEmpty && !model.isLoading {
                    Text(shortQualityLabel(model.streamLabel))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.accent.opacity(0.9))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            qualityButton
            if model.canShowEpisodeList {
                Button(action: {
                    model.onUserInteraction?()
                    model.showEpisodes = true
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 12, weight: .semibold))
                        Text("选集")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14 + max(insets.leading, insets.trailing))
        .padding(.top, 6 + insets.top)
    }

    @ViewBuilder private var qualityButton: some View {
        if model.canShowQualityPicker {
            Button(action: {
                model.onUserInteraction?()
                model.showQualityPicker = true
            }) {
                HStack(spacing: 4) {
                    Text(shortQualityLabel(model.streamLabel))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Capsule().fill(Theme.accent.opacity(0.28)))
                .overlay(Capsule().stroke(Theme.accent.opacity(0.55), lineWidth: 1))
            }
            .buttonStyle(.plain)
        } else if !model.streamLabel.isEmpty && !model.isLoading {
            Text(model.streamLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.88))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .lineLimit(1)
        }
    }

    private func bottomBar(insets: EdgeInsets) -> some View {
        VStack(spacing: 6) {
            if !model.isLoading && model.errorMessage == nil {
                seekBar
                HStack(spacing: 10) {
                    Text(formatTime(displayPosition))
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.82))
                        .frame(minWidth: 44, alignment: .leading)

                    Spacer(minLength: 0)

                    HStack(spacing: model.isLandscape ? 14 : 20) {
                        if model.hasPrevious {
                            Button(action: {
                                model.onUserInteraction?()
                                model.onPrevious?()
                            }) {
                                Image(systemName: "backward.end.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }

                        Button(action: {
                            model.onUserInteraction?()
                            model.onTogglePlay?()
                        }) {
                            ZStack {
                                if model.isBuffering && !model.isPlaying {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                } else {
                                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 21, weight: .bold))
                                        .foregroundColor(.white)
                                }
                            }
                            .frame(width: 54, height: 54)
                            .background(Circle().fill(Color.white.opacity(0.16)))
                        }
                        .buttonStyle(.plain)

                        if model.hasNext {
                            Button(action: {
                                model.onUserInteraction?()
                                model.onNext?()
                            }) {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer(minLength: 0)

                    speedMenu
                    fullscreenButton
                    Text(formatTime(model.duration))
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.82))
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.bottom, 8 + insets.bottom)
    }

    private var seekBar: some View {
        Slider(
            value: Binding<Double>(
                get: {
                    if dragging { return dragValue }
                    return min(max(model.position, 0), max(model.duration, 1))
                },
                set: { newValue in
                    dragValue = newValue
                }
            ),
            in: 0...max(model.duration, 1),
            onEditingChanged: { editing in
                model.onUserInteraction?()
                if editing {
                    dragging = true
                    dragValue = model.position
                    model.isSeeking = true
                } else {
                    dragging = false
                    model.isSeeking = false
                    model.onSeek?(dragValue)
                }
            }
        )
        .tint(Theme.accent)
        .padding(.horizontal, 12)
    }

    private var speedMenu: some View {
        Menu {
            ForEach(PlayerViewModel.speedOptions, id: \.self) { option in
                Button(action: {
                    model.onUserInteraction?()
                    model.onChangeSpeed?(option)
                }) {
                    if abs(option - model.speed) < 0.001 {
                        Label(speedText(option), systemImage: "checkmark")
                    } else {
                        Text(speedText(option))
                    }
                }
            }
        } label: {
            Text(speedText(model.speed))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.14)))
        }
    }

    private var fullscreenButton: some View {
        Button(action: {
            model.onUserInteraction?()
            model.onToggleFullscreen?()
        }) {
            HStack(spacing: 4) {
                Image(systemName: model.isLandscape ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .bold))
                Text(model.isLandscape ? "竖屏" : "全屏")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.isLandscape ? "恢复竖屏" : "横屏全屏")
    }

    // MARK: - Center state (loading / error / buffering)

    @ViewBuilder private var centerState: some View {
        if model.isLoading || model.isSwitchingQuality {
            loadingView
        } else if let message = model.errorMessage {
            errorView(message)
        } else if model.isBuffering && !model.isPlaying {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                .scaleEffect(1.4)
        }
    }

    private var loadingView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                .scaleEffect(1.3)
            Text(model.isSwitchingQuality ? "正在切换画质…" : model.statusText)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Color.white.opacity(0.86))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.55))
        )
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30))
                .foregroundColor(Color(hex: 0xFBBF24))
            Text("播放失败")
                .font(.system(size: 17, weight: .bold))
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(Color.white.opacity(0.82))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button(action: { model.onRetry?() }) {
                    Text("重试")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 96, height: 40)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)

                if model.canShowQualityPicker {
                    Button(action: { model.showQualityPicker = true }) {
                        Text("换画质")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 96, height: 40)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }

                Button(action: { model.onClose?() }) {
                    Text("返回")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 96, height: 40)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(22)
        .frame(maxWidth: 340)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(hex: 0x0B1220, opacity: 0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .padding(.horizontal, 22)
    }

    // MARK: - Quality sheet

    private var qualitySheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.qualityOptions) { option in
                        Button(action: {
                            model.onUserInteraction?()
                            model.showQualityPicker = false
                            model.onSelectQuality?(option.id)
                        }) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.label)
                                        .font(.system(size: 14, weight: option.id == model.currentQualityId ? .bold : .medium))
                                        .foregroundColor(option.id == model.currentQualityId ? Theme.accent : Theme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    if option.isOriginal {
                                        Text("仅当原片为 MP4/MOV 时可用")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Theme.textSecondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if option.id == model.currentQualityId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(Theme.accent)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(option.id == model.currentQualityId ? Theme.accent.opacity(0.12) : Theme.fieldBackground)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
            .background(Theme.screenBackground.ignoresSafeArea())
            .navigationTitle("画质")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        model.showQualityPicker = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Episode sheet

    private var episodeSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.episodeRows) { row in
                        Button(action: {
                            model.onUserInteraction?()
                            model.onSelectEpisode?(row.id)
                        }) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.title)
                                        .font(.system(size: 14, weight: row.isCurrent ? .bold : .medium))
                                        .foregroundColor(row.isCurrent ? Theme.accent : Theme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    if !row.subtitle.isEmpty && row.subtitle != row.title {
                                        Text(row.subtitle)
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Theme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                if row.isCurrent {
                                    Image(systemName: "play.circle.fill")
                                        .foregroundColor(Theme.accent)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(row.isCurrent ? Theme.accent.opacity(0.12) : Theme.fieldBackground)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
            .background(Theme.screenBackground.ignoresSafeArea())
            .navigationTitle("选集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        model.showEpisodes = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Helpers

    private var displayPosition: Double {
        dragging ? dragValue : model.position
    }

    private func glassButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.black.opacity(0.42)))
                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func speedText(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text + "x"
    }

    private func shortQualityLabel(_ raw: String) -> String {
        let parts = raw.components(separatedBy: " · ")
        return parts.first?.nonEmpty ?? (raw.nonEmpty ?? "画质")
    }
}
