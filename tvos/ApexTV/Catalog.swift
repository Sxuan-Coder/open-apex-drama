import Foundation

struct Series: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let coverUrl: String?
    let episodeCount: Int?
}

struct Episode: Decodable, Identifiable {
    let id: String
    let number: Int
    let title: String?
    let playable: Bool?
}

struct Page<Item: Decodable>: Decodable {
    let items: [Item]?
    let next: String
}

struct MediaModel: Decodable {
    struct Stream: Decodable {
        let url: String?
        let backupUrl: String?
        let codec: String?
        let protected: Bool?
        let dash: Bool?
        let height: Int?
    }
    let streams: [Stream]?

    var urls: [URL] {
        var seen = Set<URL>()
        return (streams ?? [])
            .filter { $0.protected != true && $0.dash != true && $0.codec?.lowercased() != "bytevc2" }
            .sorted { ($0.height ?? 0) > ($1.height ?? 0) }
            .flatMap { [$0.url, $0.backupUrl] }
            .compactMap { address in
                guard let address, let url = URL(string: address),
                      ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                      url.host != nil, seen.insert(url).inserted else { return nil }
                return url
            }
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
