import Foundation

struct ResolvedStream: Hashable {
    let url: URL
    let headers: [String: String]
    let label: String
    let isHLS: Bool
    let qualityId: String
    let isOriginal: Bool
}

/// One selectable quality row, mirroring the official Android player's `showQualityPicker()`.
struct QualityOption: Identifiable, Hashable {
    let id: String
    let label: String
    let stream: ResolvedStream
    let isOriginal: Bool
}

/// Picks streams AVPlayer can actually play.
/// The official Android client can fall back to libmpv for MKV / REMUX originals; AVPlayer cannot,
/// so on iOS we prefer the server-side HLS transcode (`m3u8_url`) and only fall back to original
/// streams when they are plain MP4/MOV containers.
enum StreamResolver {
    static func hasAnyStream(_ info: PlayInfo) -> Bool {
        if let transcodes = info.transcodes {
            for tc in transcodes {
                if tc.m3u8Url?.nonEmpty != nil {
                    return true
                }
                let format = (tc.format ?? "").lowercased()
                let isHLS = format.contains("hls") || format.contains("m3u8") || (tc.url ?? "").lowercased().contains(".m3u8")
                if isHLS && (tc.stream302Url?.nonEmpty != nil || tc.url?.nonEmpty != nil) {
                    return true
                }
            }
        }
        if let original = info.original {
            if original.directUrl?.nonEmpty != nil || original.stream302Url?.nonEmpty != nil || original.url?.nonEmpty != nil {
                return true
            }
        }
        return false
    }

    /// All playable qualities for the current episode, ordered: original first, then transcodes
    /// from highest to lowest resolution. Mirrors Android's quality bottom sheet.
    static func availableQualities(from info: PlayInfo, origin: String) -> [QualityOption] {
        var options: [QualityOption] = []
        var usedIDs: Set<String> = []

        if let original = pickOriginal(from: info, origin: origin) {
            let ext = (info.container ?? "").nonEmpty ?? ((info.fileName ?? "") as NSString).pathExtension.nonEmpty ?? "MP4"
            let option = QualityOption(
                id: "original",
                label: "原画直连 · \(ext.uppercased())",
                stream: original,
                isOriginal: true
            )
            options.append(option)
            usedIDs.insert(option.id)
        }

        if let transcodes = info.transcodes {
            for tc in transcodes {
                guard let stream = makeTranscodeStream(tc, origin: origin) else { continue }
                var id = tc.resolution?.nonEmpty ?? tc.label?.nonEmpty ?? "转码"
                if usedIDs.contains(id) {
                    id = "\(id)-\(stream.url.lastPathComponent)"
                }
                guard !usedIDs.contains(id) else { continue }
                usedIDs.insert(id)
                options.append(QualityOption(id: id, label: stream.label, stream: stream, isOriginal: false))
            }
        }

        // Keep "original" pinned at the top; sort transcoded tiers by resolution descending.
        let originals = options.filter { $0.isOriginal }
        let transcoded = options.filter { !$0.isOriginal }.sorted {
            resolutionRank($0.id) > resolutionRank($1.id)
        }
        return originals + transcoded
    }

    static func pick(from info: PlayInfo, origin: String, preferredQuality: String) -> ResolvedStream? {
        let options = availableQualities(from: info, origin: origin)
        return selectInitial(options: options, info: info, preferredQuality: preferredQuality)?.stream
    }

    /// Human readable hint for the "no playable stream" error.
    static func unsupportedHint(for info: PlayInfo) -> String {
        let ext = (info.container ?? "").nonEmpty ?? ((info.fileName ?? "") as NSString).pathExtension.nonEmpty ?? "未知"
        return "该片源为 \(ext.uppercased()) 格式，且服务器当前没有返回可用的 HLS 转码流。\n\niOS 原生播放器仅支持 HLS 与 MP4/MOV；如使用新版 Android 客户端或网页端可播放的原盘格式（如 MKV、REMUX），请检查服务器转码/夸克 TV 取链配置后重试。"
    }

    // MARK: - Initial quality selection

    static func selectInitial(
        options: [QualityOption],
        info: PlayInfo,
        preferredQuality: String
    ) -> QualityOption? {
        guard !options.isEmpty else { return nil }
        let transcoded = options.filter { !$0.isOriginal }
        let original = options.first { $0.isOriginal }

        switch preferredQuality.lowercased() {
        case "4k", "2160p":
            if let hit = transcoded.first(where: { matches($0, ["4k", "2160"]) }) { return hit }
        case "1080p":
            if let hit = transcoded.first(where: { matches($0, ["1080"]) }) { return hit }
        case "720p":
            if let hit = transcoded.first(where: { matches($0, ["720"]) }) { return hit }
        case "low", "流畅":
            if let lowest = transcoded.last { return lowest }
        default:
            break
        }

        // "auto": follow the server's recommended resolution (same idea as the Android client).
        let recommended = info.recommendedResolutionText?.lowercased() ?? ""
        if recommended == "original" || recommended == "原画" {
            if let original = original { return original }
        }
        if !recommended.isEmpty {
            let desired = resolutionRank(recommended)
            if desired > 0 {
                let ranked = transcoded.sorted {
                    abs(resolutionRank($0.id) - desired) < abs(resolutionRank($1.id) - desired)
                }
                if let best = ranked.first { return best }
            }
        }
        return transcoded.first ?? original
    }

    private static func matches(_ option: QualityOption, _ needles: [String]) -> Bool {
        let text = (option.id + " " + option.label).lowercased()
        return needles.contains { text.contains($0) }
    }

    // MARK: - Transcode stream construction

    /// The server returns `m3u8_url` for HLS transcodes; `stream_302_url` and `url` are
    /// fallbacks. Prefer the server-proxied HLS manifest because it avoids cross-origin
    /// redirect / header issues in AVPlayer.
    private static func makeTranscodeStream(_ tc: TranscodeStream, origin: String) -> ResolvedStream? {
        let format = (tc.format ?? "").lowercased()
        let rawURL = tc.url?.lowercased() ?? ""
        let isHLSFormat = format.contains("hls") || format.contains("m3u8") || rawURL.contains(".m3u8")

        var url: URL?
        var kind = "HLS"
        if let m3u8 = tc.m3u8Url?.nonEmpty, let built = absoluteURL(m3u8, origin: origin) {
            url = built
            kind = "HLS"
        } else if isHLSFormat {
            if let redirect = tc.stream302Url?.nonEmpty, let built = absoluteURL(redirect, origin: origin) {
                url = built
                kind = "302"
            } else if let direct = tc.url?.nonEmpty, let built = absoluteURL(direct, origin: origin) {
                url = built
                kind = "HLS"
            }
        }
        guard let finalURL = url else { return nil }

        let name = tc.label?.nonEmpty ?? tc.resolution?.nonEmpty ?? "云端转码"
        let resolution = tc.resolution?.nonEmpty ?? name
        return ResolvedStream(
            url: finalURL,
            headers: [:],
            label: "\(name) · \(kind)",
            isHLS: true,
            qualityId: resolution,
            isOriginal: false
        )
    }

    static func resolutionRank(_ text: String) -> Int {
        let lower = text.lowercased()
        if lower.contains("2160") || lower.contains("4k") || lower.contains("uhd") { return 2160 }
        if lower.contains("1440") || lower.contains("2k") { return 1440 }
        if lower.contains("1080") || lower.contains("fhd") { return 1080 }
        if lower.contains("720") { return 720 }
        if lower.contains("480") { return 480 }
        if lower.contains("360") { return 360 }
        let digits = lower.compactMap { $0.isNumber ? $0 : nil }
        if !digits.isEmpty, let value = Int(String(digits)) {
            return value
        }
        return 0
    }

    // MARK: - Original stream fallback (MP4/MOV only)

    private static func pickOriginal(from info: PlayInfo, origin: String) -> ResolvedStream? {
        guard let original = info.original else { return nil }

        var ext = (info.container ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if ext.isEmpty {
            ext = ((info.fileName ?? "") as NSString).pathExtension.lowercased()
        }
        let playable: Set<String> = ["mp4", "m4v", "mov"]
        guard playable.contains(ext) else { return nil }

        var headers: [String: String] = [:]
        if let directHeaders = original.directHeaders {
            for (key, value) in directHeaders where !value.isEmpty {
                headers[key] = value
            }
        }

        if let direct = original.directUrl?.nonEmpty,
           direct.hasPrefix("http://") || direct.hasPrefix("https://"),
           let url = URL(string: direct) {
            return ResolvedStream(url: url, headers: headers, label: "原画 \(ext.uppercased())", isHLS: false, qualityId: "original", isOriginal: true)
        }
        if let url = absoluteURL(original.stream302Url, origin: origin) ?? absoluteURL(original.url, origin: origin) {
            return ResolvedStream(url: url, headers: headers, label: "原画 \(ext.uppercased())", isHLS: false, qualityId: "original", isOriginal: true)
        }
        return nil
    }

    private static func absoluteURL(_ raw: String?, origin: String) -> URL? {
        guard let text = raw?.nonEmpty else { return nil }
        if text.hasPrefix("http://") || text.hasPrefix("https://") {
            return URL(string: text)
        }
        if text.hasPrefix("/") {
            let base = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return URL(string: base + text)
        }
        return URL(string: text)
    }
}
