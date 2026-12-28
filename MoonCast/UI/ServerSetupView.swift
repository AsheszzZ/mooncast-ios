import SwiftUI
import UIKit

/// First-launch / server onboarding screen. Always dark, with a single job: connect to a MoonCast server.
struct ServerSetupView: View {
    let initialURL: String
    let onDone: (String) -> Void

    @State private var urlText: String
    @State private var recent: [String]
    @State private var isTesting = false
    @State private var errorText: String?
    @State private var lastTestedOrigin: String?
    @FocusState private var fieldFocused: Bool

    init(initialURL: String, recentServers: [String], onDone: @escaping (String) -> Void) {
        self.initialURL = initialURL
        self.onDone = onDone
        _urlText = State(initialValue: initialURL)
        _recent = State(initialValue: recentServers)
    }

    var body: some View {
        ZStack {
            background
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    header
                    card
                    if let message = errorText {
                        errorBanner(message)
                    }
                    if !recent.isEmpty {
                        recentSection
                    }
                    footer
                }
                .padding(.horizontal, 22)
                .padding(.top, 52)
                .padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sections

    private var background: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x0A1230), Color(hex: 0x05070F)],
                startPoint: .top,
                endPoint: .bottom
            )
            Circle()
                .fill(Theme.accent.opacity(0.38))
                .frame(width: 340, height: 340)
                .blur(radius: 95)
                .offset(x: -70, y: -270)
            Circle()
                .fill(Color(hex: 0xFFD58A, opacity: 0.12))
                .frame(width: 230, height: 230)
                .blur(radius: 70)
                .offset(x: 100, y: -190)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.22))
                    .frame(width: 92, height: 92)
                Circle()
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
                    .frame(width: 92, height: 92)
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundColor(Color(hex: 0xFFF1CC))
            }
            Text("月映")
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Text("MOONCAST · iOS 客户端")
                .kerning(1.4)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.5))
        }
        .padding(.bottom, 6)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("连接到你的月映服务器")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                Text("填写部署在 NAS / 飞牛 / Docker 上的月映访问地址")
                    .font(.system(size: 12))
                    .foregroundColor(Color.white.opacity(0.5))
            }

            HStack(spacing: 10) {
                Image(systemName: "server.rack")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.45))
                TextField("http://192.168.1.10:5220", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white)
                    .tint(Theme.accent)
                    .focused($fieldFocused)
                    .submitLabel(.go)
                    .onSubmit { connect() }
                    .disabled(isTesting)
                if !urlText.isEmpty && !isTesting {
                    Button(action: { urlText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Color.white.opacity(0.3))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )

            Button(action: connect) {
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(0.85)
                    }
                    Text(isTesting ? "正在连接…" : "测试并进入")
                        .font(.system(size: 15, weight: .bold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isTesting ? Theme.accent.opacity(0.55) : Theme.accent)
                )
            }
            .buttonStyle(.plain)
            .disabled(isTesting)
            .padding(.top, 2)

            Button(action: pasteFromClipboard) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 12))
                    Text("从剪贴板粘贴地址")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundColor(Color.white.opacity(0.65))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .disabled(isTesting)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func errorBanner(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: 0xF59E0B))
                    .padding(.top, 1)
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundColor(Color.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if lastTestedOrigin != nil {
                Button(action: enterAnyway) {
                    Text("忽略检测，仍然进入")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.88))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: 0x7C2D12, opacity: 0.30))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.accent.opacity(0.18), lineWidth: 1)
        )
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近使用")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.45))
            ForEach(recent, id: \.self) { item in
                Button(action: {
                    urlText = item
                    errorText = nil
                    lastTestedOrigin = nil
                }) {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13))
                            .foregroundColor(Color.white.opacity(0.5))
                        Text(item)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.85))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("客户端只负责界面外壳与原生播放，账号、影库与影片数据都保存在你自己的月映服务器中。")
                .font(.system(size: 12))
                .foregroundColor(Color.white.opacity(0.42))
                .multilineTextAlignment(.center)
            Text("第三方开源客户端 · AGPL-3.0 · 非官方")
                .font(.system(size: 10.5))
                .foregroundColor(Color.white.opacity(0.28))
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func pasteFromClipboard() {
        if let text = UIPasteboard.general.string?.nonEmpty {
            urlText = text
            errorText = nil
            lastTestedOrigin = nil
        }
    }

    private func connect() {
        fieldFocused = false
        guard !isTesting else { return }
        guard let origin = AppSettings.normalizeServerURL(urlText) else {
            errorText = "地址格式不正确。示例：http://192.168.1.10:5220 或 https://moon.example.com"
            lastTestedOrigin = nil
            return
        }
        urlText = origin
        isTesting = true
        errorText = nil
        lastTestedOrigin = origin
        DiagnosticLog.shared.info("setup", "testing \(origin)")

        Task {
            do {
                let health = try await MoonCastAPI.checkHealth(origin: origin)
                let version = health.version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let suffix = version.isEmpty ? "" : " v\(version)"
                DiagnosticLog.shared.info("setup", "connected \(origin) MoonCast\(suffix)")
                AppSettings.shared.serverURL = origin
                AppSettings.shared.rememberServer(origin)
                await MainActor.run {
                    isTesting = false
                    onDone(origin)
                }
            } catch {
                DiagnosticLog.shared.error("setup", "connect failed \(origin): \(error.localizedDescription)")
                await MainActor.run {
                    isTesting = false
                    errorText = "连接失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func enterAnyway() {
        guard let origin = lastTestedOrigin else { return }
        AppSettings.shared.serverURL = origin
        AppSettings.shared.rememberServer(origin)
        onDone(origin)
    }
}
