import Foundation

struct Series: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let coverUrl: String?
    let episodeCount: Int?
    var description: String? = nil
    var isMultiSeason: Bool? = nil
    var position: Int? = nil
}

struct Episode: Codable, Identifiable, Hashable {
    let id: String
    let number: Int
    let title: String?
    let playable: Bool?
}

struct Page<Item: Decodable>: Decodable {
    let items: [Item]?
    var contents: [RankGroup]?
    let next: String
}

struct MediaModel: Decodable {
    struct Stream: Decodable {
        let url: String?
        let backupUrl: String?
        let codec: String?
        let protected: Bool?
        let dash: Bool?
        let encryption: String?
        let height: Int?
    }
    let streams: [Stream]?

    let contentKey: String?
    let keyUnavailable: Bool?

    struct Candidate {
        let url: URL
        let key: String?
        let height: Int
    }

    var candidates: [Candidate] {
        var options = [Candidate]()
        var seen = Set<URL>()
        let ordered = (streams ?? []).sorted {
            if ($0.protected == true) != ($1.protected == true) { return $0.protected != true }
            return ($0.height ?? 0) > ($1.height ?? 0)
        }
        for stream in ordered {
            guard stream.dash != true, stream.codec?.lowercased() != "bytevc2" else { continue }
            var key: String?
            if stream.protected == true {
                guard stream.encryption == "cenc-aes-ctr", let contentKey,
                      contentKey.utf8.count == 32, contentKey.allSatisfy({ $0.isASCII && $0.isHexDigit })
                else { continue }
                key = contentKey
            }
            for address in [stream.url, stream.backupUrl].compactMap({ $0 }) {
                guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
                      ["https", "http"].contains(scheme), url.host != nil,
                      seen.insert(url).inserted else { continue }
                options.append(Candidate(url: url, key: key, height: stream.height ?? 0))
            }
        }
        return options
    }
}

struct TVError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum Catalog {
    // Go calls block until completion. Keep them off the UI actor.
    static func load<T: Decodable>(_ type: T.Type, _ operation: String,
                                   id: String = "", cursor: String = "") async throws -> T {
        let data = try await Task.detached(priority: .userInitiated) {
            let directory = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            let profile = directory.appendingPathComponent("apex-anonymous.json")
            guard let raw = ApexRequest(profile.path, operation, id, cursor) else {
                throw TVError(message: "内容服务未返回数据")
            }
            defer { free(raw) }
            return Data(bytes: raw, count: strlen(raw))
        }.value
        try Task.checkCancellation()
        if let failure = try? JSONDecoder().decode([String: String].self, from: data),
           let message = failure["error"] { throw TVError(message: message) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }
}

struct FilterRow: Decodable {
    struct Option: Decodable { let name: String; let value: String }
    let key: String
    let name: String
    let options: [Option]
}

struct Album: Decodable {
    struct Season: Decodable { let seriesId: String; let title: String?; let index: Int? }
    let seasons: [Season]?
}

struct Comment: Decodable, Identifiable {
    let id: String
    let text: String
    let offsetMs: Int
}

func jsonArgument<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

struct RankGroup: Decodable {
    struct Board: Decodable { let id: String; let name: String }
    let id: String
    let name: String
    let boards: [Board]?
}
struct Suggestion: Decodable { let text: String }
