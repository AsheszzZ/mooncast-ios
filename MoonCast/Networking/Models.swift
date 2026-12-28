import Foundation

// MARK: - Server models

struct APIHealth: Decodable {
    var status: String?
    var app: String?
    var version: String?
    var commit: String?
}

struct OriginalStream: Decodable {
    var url: String?
    var stream302Url: String?
    var webPlayable: Bool?
    var directUrl: String?
    var directHeaders: [String: String]?
    var directNoCookie: Bool?
}

struct TranscodeStream: Decodable {
    var resolution: String?
    var label: String?
    var format: String?
    var width: Int?
    var height: Int?
    var size: Int64?
    var bitrate: Double?
    var url: String?
    var stream302Url: String?
    var m3u8Url: String?
}

struct PlayInfo: Decodable {
    var fileId: String?
    var fileName: String?
    var fileSize: Int64?
    var container: String?
    var recommendedMode: String?
    var recommendedResolution: String?
    var recommendedRes: String?
    var original: OriginalStream?
    var transcodes: [TranscodeStream]?

    var recommendedResolutionText: String? {
        recommendedResolution?.nonEmpty ?? recommendedRes?.nonEmpty
    }
}

struct CloudSubtitle: Decodable {
    var fid: String?
    var fileName: String?
    var url: String?
}

struct PreviewSessionInfo: Decodable {
    var id: String?
    var primaryFid: String?
    var fileName: String?
    var mediaType: String?
    var shareUrl: String?
    var sharePwd: String?
}

struct PreparePreviewResponse: Decodable {
    var session: PreviewSessionInfo?
    var play: PlayInfo?
    var subtitles: [CloudSubtitle]?
    var libraryItemId: Int64?
}

// MARK: - Player bridge payload (built by the MoonCast web frontend)

struct PlayerEpisode {
    var fid: String = ""
    var shareFid: String = ""
    var name: String = ""
    var fileName: String = ""
    var size: Int64 = 0
    var episodeId: Int64 = 0

    var displayName: String {
        if let value = name.nonEmpty { return value }
        if let value = fileName.nonEmpty { return value }
        let trimmedFid = fid.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedFid.isEmpty ? "未命名剧集" : trimmedFid
    }
}

struct SubtitleRef {
    var fid: String = ""
    var fileName: String = ""
    var url: String = ""
}

struct PlayerPayload {
    var mode: String = "library"
    var title: String = "月映"
    var fid: String = ""
    var mediaKey: String = ""
    var mediaId: Int64 = 0
    var sessionId: String = ""
    var roomId: String = ""
    var episodeId: Int64 = 0
    var isHost: Bool = false
    var allowMemberControl: Bool = true
    var currentUserId: Int64 = 0
    var posterPath: String = ""
    var resumeSec: Double = 0
    var currentIndex: Int = 0
    var episodes: [PlayerEpisode] = []
    var subtitles: [SubtitleRef] = []
    var shareUrl: String = ""
    var sharePwd: String = ""
    var serverOrigin: String = ""
    var authToken: String = ""

    static func parse(jsonString: String) -> PlayerPayload? {
        guard
            let data = jsonString.data(using: .utf8),
            let raw = try? JSONSerialization.jsonObject(with: data),
            let dict = raw as? [String: Any]
        else {
            return nil
        }

        var payload = PlayerPayload()
        payload.mode = payloadString(dict["mode"], fallback: "library")
        payload.title = payloadString(dict["title"], fallback: "月映")
        payload.fid = payloadString(dict["fid"])
        payload.mediaKey = payloadString(dict["mediaKey"])
        payload.mediaId = payloadInt64(dict["mediaId"])
        payload.sessionId = payloadString(dict["sessionId"])
        payload.roomId = payloadString(dict["roomId"])
        payload.episodeId = payloadInt64(dict["episodeId"])
        payload.isHost = payloadBool(dict["isHost"])
        payload.allowMemberControl = payloadBool(dict["allowMemberControl"], fallback: true)
        payload.currentUserId = payloadInt64(dict["currentUserId"])
        payload.posterPath = payloadString(dict["posterPath"])
        payload.resumeSec = payloadDouble(dict["resumeSec"])
        payload.currentIndex = max(0, Int(payloadInt64(dict["currentIndex"])))
        payload.shareUrl = payloadString(dict["shareUrl"])
        payload.sharePwd = payloadString(dict["sharePwd"])
        payload.serverOrigin = payloadString(dict["serverOrigin"])
        payload.authToken = payloadString(dict["authToken"])

        if let rawEpisodes = dict["episodes"] as? [[String: Any]] {
            payload.episodes = rawEpisodes.map { item in
                var ep = PlayerEpisode()
                ep.fid = payloadString(item["fid"])
                ep.shareFid = payloadString(item["shareFid"])
                let name = payloadString(item["name"])
                ep.name = name
                let file = payloadString(item["fileName"])
                ep.fileName = file.isEmpty ? name : file
                ep.size = payloadInt64(item["size"])
                let epId = payloadInt64(item["episodeId"])
                ep.episodeId = epId != 0 ? epId : payloadInt64(item["id"])
                return ep
            }
        }

        if let rawSubtitles = dict["subtitles"] as? [[String: Any]] {
            payload.subtitles = rawSubtitles.map { item in
                var sub = SubtitleRef()
                sub.fid = payloadString(item["fid"])
                let fileName = payloadString(item["fileName"])
                sub.fileName = fileName.isEmpty ? payloadString(item["name"]) : fileName
                sub.url = payloadString(item["url"])
                return sub
            }
        }

        return payload
    }
}

private func payloadString(_ value: Any?, fallback: String = "") -> String {
    if let text = value as? String { return text }
    if let number = value as? NSNumber { return number.stringValue }
    return fallback
}

private func payloadInt64(_ value: Any?) -> Int64 {
    if let number = value as? NSNumber { return number.int64Value }
    if let text = value as? String, let parsed = Int64(text) { return parsed }
    return 0
}

private func payloadDouble(_ value: Any?) -> Double {
    if let number = value as? NSNumber { return number.doubleValue }
    if let text = value as? String, let parsed = Double(text) { return parsed }
    return 0
}

private func payloadBool(_ value: Any?, fallback: Bool = false) -> Bool {
    if let flag = value as? Bool { return flag }
    if let number = value as? NSNumber { return number.boolValue }
    if let text = value as? String { return text == "true" || text == "1" }
    return fallback
}
