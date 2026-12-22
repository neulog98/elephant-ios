import Foundation

public enum Area: String, Codable, CaseIterable, Identifiable, Sendable {
    case sillim, bongcheon
    public var id: String { rawValue }
    public var name: String { self == .sillim ? "신림권" : "봉천권" }
}

public enum PostBody {
    public static func normalize(_ body: String) -> String {
        let trim = CharacterSet(charactersIn:
            "\u{9}\u{A}\u{B}\u{C}\u{D}\u{20}\u{85}\u{A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}")
        return body.precomposedStringWithCanonicalMapping.trimmingCharacters(in: trim)
    }
    public static func count(_ body: String) -> Int { normalize(body).unicodeScalars.count }
    public static func valid(_ body: String) -> Bool { (10...140).contains(count(body)) }
}

public struct Post: Codable, Identifiable, Sendable {
    public let id: String
    public let area: Area
    public let authorName: String
    public let body: String
    public let createdAt: Date
    public let imagePath: String?
    public let imagePaths: [String]?
    public var attachmentPaths: [String] {
        if let imagePaths { return Array(imagePaths.prefix(MediaLimit.count)) }
        return imagePath.map { [$0] } ?? []
    }
    enum CodingKeys: String, CodingKey {
        case id, area, authorName, body, createdAt
        case imagePath = "image_path"
        case imagePaths = "image_paths"
    }
    init(id: String, area: Area, authorName: String, body: String, createdAt: Date, imagePath: String?, imagePaths: [String]? = nil) {
        self.id = id; self.area = area; self.authorName = authorName; self.body = body
        self.createdAt = createdAt; self.imagePath = imagePath; self.imagePaths = imagePaths
    }
}

public enum PostFailure: Error, Equatable, Sendable {
    case invalidInput, unauthorized, rejected(Int), rateLimited(Date?), unreachable, uncertain
}

public protocol PostStore: Sendable {
    func feed(_ area: Area) async throws -> [Post]
    func publish(area: Area, body: String, images: [Data]) async throws -> Post
    func image(for post: Post, at index: Int) async throws -> Data?
}

public enum ContractJSON {
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = parser.date(from: value) { return date }
            parser.formatOptions = [.withInternetDateTime]
            if let date = parser.date(from: value) { return date }
            throw PostFailure.invalidInput
        }
        return decoder
    }
}

public actor DemoPosts: PostStore {
    private var rows: [Post]
    private var photos = [String: [Data]]()
    public init(now: Date = Date()) {
        rows = [
            Post(id: "demo-003", area: .sillim, authorName: "도림천집",
                 body: "도림천 산책길에 물웅덩이가 있어요. 자전거는 내려서 지나가면 좋아요.",
                 createdAt: now.addingTimeInterval(-600), imagePath: nil),
            Post(id: "demo-002", area: .sillim, authorName: "시장앞",
                 body: "신림역 근처에 아침 일찍 문 여는 카페가 있을까요?",
                 createdAt: now.addingTimeInterval(-1200), imagePath: nil),
            Post(id: "demo-001", area: .bongcheon, authorName: "파란우산",
                 body: "봉천역 근처에 우산 수리 맡길 만한 곳을 찾고 있어요.",
                 createdAt: now.addingTimeInterval(-1800), imagePath: nil)
        ]
    }
    public func feed(_ area: Area) async throws -> [Post] { Array(rows.lazy.filter { $0.area == area }.prefix(20)) }
    public func publish(area: Area, body: String, images: [Data]) async throws -> Post {
        guard PostBody.valid(body), MediaLimit.valid(images) else { throw PostFailure.invalidInput }
        let id = UUID().uuidString.lowercased()
        let post = Post(id: id, area: area, authorName: "나", body: PostBody.normalize(body),
                        createdAt: Date(), imagePath: images.isEmpty ? nil : "/posts/\(id)/image",
                        imagePaths: images.indices.map { "/posts/\(id)/images/\($0)" })
        rows.insert(post, at: 0)
        photos[id] = images
        let old = rows.filter { $0.area == area }.dropFirst(20).map(\.id)
        rows.removeAll { old.contains($0.id) }
        for id in old { photos.removeValue(forKey: id) }
        return post
    }
    public func image(for post: Post, at index: Int) async throws -> Data? {
        guard let images = photos[post.id], images.indices.contains(index) else { return nil }
        return images[index]
    }
}

public enum MediaLimit {
    public static let count = 3
    public static func valid(_ images: [Data]) -> Bool {
        images.count <= count && images.allSatisfy(isJPEG)
    }
    public static let bytes = 2 * 1024 * 1024
    public static func isJPEG(_ data: Data) -> Bool {
        (4...bytes).contains(data.count) && data.starts(with: [0xff, 0xd8, 0xff])
    }
}
