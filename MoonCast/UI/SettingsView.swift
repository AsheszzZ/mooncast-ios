import SwiftUI
import UIKit

/// Native "client settings" sheet, opened by the web frontend through `MoonCastNative.openServerSettings()`.
struct SettingsView: View {
    let initialOrigin: String
    let onClose: () -> Void
    let onApplyServer: (String) -> Void
    let onReload: () -> Void
    let onLogout: () -> Void
    let onCopyLogs: () -> Void

    @State private var originText: String
    @State private var quality: String
    @State private var isTesting = false
    @State private var serverMessage: String?
    @State private var serverMessageIsError = false
    @State private var hasToken: Bool
    @State private var copied = false

    init(
        initialOrigin: String,
        onClose: @escaping () -> Void,
        onApplyServer: @escaping (String) -> Void,
        onReload: @escaping () -> Void,
        onLogout: @escaping () -> Void,
        onCopyLogs: @escaping () -> Void
    ) {
        self.initialOrigin = initialOrigin
        self.onClose = onClose
        self.onApplyServer = onApplyServer
        self.onReload = onReload
        self.onLogout = onLogout
        self.onCopyLogs = onCopyLogs
        _originText = State(initialValue: initialOrigin)
        _quality = State(initialValue: AppSettings.shared.preferredQuality)
        _hasToken = State(initialValue: AppSettings.shared.authToken != nil)
    }

    var body: some View {
        NavigationStack {
            List {
                serverSection
                playbackSection
                accountSection
                diagnosticSection
                aboutSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.screenBackground.ignoresSafeArea())
            .navigationTitle("客户端设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成", action: onClose)
                }
            }
        }
    }

    // MARK: - Sections

    private var serverSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("服务器地址")
                    .font(.footnote)
                    .foregroundColor(Theme.textSecondary)
                TextField("http://192.168.1.10:5220", text: $originText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .disabled(isTesting)
                    .font(.system(size: 15, weight: .medium))
                if let message = serverMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(serverMessageIsError ? Theme.danger : Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: saveServer) {
                    HStack(spacing: 6) {
                        if isTesting {
                            ProgressView()
                                .scaleEffect(0.8)
                        }
                        Text(isTesting ? "正在检测…" : "测试并保存")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .disabled(isTesting)
            }
            .padding(.vertical, 4)

            Button(action: onReload) {
                Label("重新加载页面", systemImage: "arrow.clockwise")
            }
        } header: {
            Text("服务器")
        } footer: {
            Text("更换服务器会清空当前登录状态与网页缓存。")
        }
    }

    private var playbackSection: some View {
        Section {
            Picker("默认起播画质", selection: $quality) {
                Text("自动（服务端推荐）").tag("auto")
                Text("4K 转码").tag("4k")
                Text("1080P 转码").tag("1080p")
                Text("720P 转码").tag("720p")
                Text("流畅（最低档）").tag("low")
            }
            .pickerStyle(.menu)
            .onChange(of: quality) { newValue in
                AppSettings.shared.preferredQuality = newValue
            }
        } header: {
            Text("原生播放")
        } footer: {
            Text("起播画质与官方桌面端 / 安卓端一致；播放时点右上角画质胶囊可随时切换分辨率，切集自动沿用当前选择。支持横屏全屏（点右下角按钮或双击画面）。")
        }
    }

    private var accountSection: some View {
        Section {
            HStack {
                Label("登录状态", systemImage: "person.crop.circle")
                Spacer()
                Text(hasToken ? "已同步登录令牌" : "未登录 / 游客")
                    .foregroundColor(Theme.textSecondary)
            }
            Button(role: .destructive, action: onLogout) {
                Label("清除登录状态并刷新", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } header: {
            Text("账号")
        } footer: {
            Text("清除后会同时移除网页端 Cookie，需要重新登录（若服务器开启了游客模式仍可浏览）。")
        }
    }

    private var diagnosticSection: some View {
        Section {
            Button(action: {
                onCopyLogs()
                copied = true
            }) {
                Label(copied ? "已复制诊断日志" : "复制诊断日志", systemImage: copied ? "checkmark.circle" : "doc.on.doc")
            }
        } header: {
            Text("诊断")
        }
    }

    private var aboutSection: some View {
        Section {
            HStack {
                Text("版本")
                Spacer()
                Text("MoonCast iOS \(Bundle.main.appVersionText)")
                    .foregroundColor(Theme.textSecondary)
            }
            HStack {
                Text("协议")
                Spacer()
                Text("AGPL-3.0")
                    .foregroundColor(Theme.textSecondary)
            }
            HStack {
                Text("类型")
                Spacer()
                Text("第三方开源客户端（非官方）")
                    .foregroundColor(Theme.textSecondary)
            }
        } header: {
            Text("关于")
        } footer: {
            Text("界面复用月映网页端以保持功能同步；播放、选集与进度上报走 iOS 原生播放器。AVPlayer 不支持的原盘格式（如 MKV / REMUX）会自动改用服务端 HLS 转码流。")
        }
    }

    // MARK: - Actions

    private func saveServer() {
        guard !isTesting else { return }
        guard let normalized = AppSettings.normalizeServerURL(originText) else {
            serverMessage = "地址格式不正确，请填写完整的 http(s) 地址"
            serverMessageIsError = true
            return
        }
        originText = normalized
        if normalized == initialOrigin {
            serverMessage = "当前已经连接到这个服务器"
            serverMessageIsError = false
            return
        }
        isTesting = true
        serverMessage = nil
        Task {
            do {
                let health = try await MoonCastAPI.checkHealth(origin: normalized)
                let version = health.version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let suffix = version.isEmpty ? "" : " v\(version)"
                DiagnosticLog.shared.info("settings", "server changed to \(normalized) MoonCast\(suffix)")
                await MainActor.run {
                    isTesting = false
                    serverMessage = "连接成功：MoonCast\(suffix)"
                    serverMessageIsError = false
                    AppSettings.shared.serverURL = normalized
                    AppSettings.shared.rememberServer(normalized)
                    onApplyServer(normalized)
                }
            } catch {
                await MainActor.run {
                    isTesting = false
                    serverMessage = "连接失败：\(error.localizedDescription)"
                    serverMessageIsError = true
                }
            }
        }
    }
}
