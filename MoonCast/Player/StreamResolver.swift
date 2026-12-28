import Foundation

struct ResolvedStream {
    let url: URL
    let headers: [String: String]
    let label: String
    let isHLS: Bool
}

/// Picks a stream that AVPlayer can actually play.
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

    static func pick(from info: PlayInfo, origin: String, preferredQuality: String) -> ResolvedStream? {
        if let hls = pickHLS(from: info, origin: origin, preferredQuality: preferredQuality) {
            return hls
        }
        return pickOriginal(from: info, origin: origin)
    }

    /// Human readable hint for the "no playable stream" error.
    static func unsupportedHint(for info: PlayInfo) -> String {
        let ext = (info.container ?? "").nonEmpty ?? ((info.fileName ?? "") as NSString).pathExtension.nonEmpty ?? "未知"
        return "该片源为 \(ext.uppercased()) 格式，且服务器当前没有返回可用的 HLS 转码流。\n\niOS 原生播放器仅支持 HLS 与 MP4/MOV；如使用新版 Android 客户端或网页端可播放的原盘格式（如 MKV、REMUX），请检查服务器转码/夸克 TV 取链配置后重试。"
    }

    // MARK: - HLS transcode candidates

    private struct HLSCandidate {
        let url: URL
        let resolution: String
        let label: String
    }

    private static func pickHLS(from info: PlayInfo, origin: String, preferredQuality: String) -> ResolvedStream? {
        guard let transcodes = info.transcodes, !transcodes.isEmpty else { return nil }
        var candidates: [HLSCandidate] = []
        for tc in transcodes {
            let format = (tc.format ?? "").lowercased()
            let isHLS = format.contains("hls") || format.contains("m3u8")
                || (tc.url ?? "").lowercased().contains(".m3u8")
                || (tc.m3u8Url?.lowercased().contains(".m3u8") ?? false)
            guard isHLS else { continue }
            let built = absoluteURL(tc.m3u8Url, origin: origin)
                ?? absoluteURL(tc.stream302Url, origin: origin)
                ?? absoluteURL(tc.url, origin: origin)
            guard let url = built else { continue }
            let resolution = tc.resolution?.nonEmpty ?? tc.label?.nonEmpty ?? ""
            let name = tc.label?.nonEmpty ?? resolution.nonEmpty ?? "HLS"
            candidates.append(HLSCandidate(url: url, resolution: resolution, label: "\(name) · HLS"))
        }
        guard !candidates.isEmpty else { return nil }

        let desiredText: String
        if preferredQuality == "auto" {
            desiredText = info.recommendedResolutionText ?? "1080p"
        } else {
            desiredText = preferredQuality
        }
        let desired = resolutionRank(desiredText)

        var best = candidates[0]
        for candidate in candidates.dropFirst() {
            let candidateDiff = abs(resolutionRank(candidate.resolution) - desired)
            let bestDiff = abs(resolutionRank(best.resolution) - desired)
            if candidateDiff < bestDiff {
                best = candidate
            } else if candidateDiff == bestDiff && resolutionRank(candidate.resolution) < resolutionRank(best.resolution) {
                best = candidate
            }
        }
        return ResolvedStream(url: best.url, headers: [:], label: best.label, isHLS: true)
    }

    private static func resolutionRank(_ text: String) -> Int {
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
            return ResolvedStream(url: url, headers: headers, label: "原画 \(ext.uppercased())", isHLS: false)
        }
        if let url = absoluteURL(original.stream302Url, origin: origin) ?? absoluteURL(original.url, origin: origin) {
            return ResolvedStream(url: url, headers: headers, label: "原画 \(ext.uppercased())", isHLS: false)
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
