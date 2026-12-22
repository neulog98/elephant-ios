import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct APIOrigin: Sendable {
    private let origin: URLComponents

    public init?(_ text: String) {
        guard var part = URLComponents(string: text),
              part.scheme?.lowercased() == "https", let host = part.host, !host.isEmpty,
              part.user == nil, part.password == nil, part.query == nil, part.fragment == nil,
              ["", "/"].contains(part.percentEncodedPath),
              part.port.map({ (1...65535).contains($0) }) != false,
              part.url != nil else { return nil }
        part.scheme = "https"
        part.path = ""
        origin = part
    }

    func posts(area: Area? = nil) -> URL? {
        var part = origin
        part.path = "/posts"
        part.queryItems = area.map { [URLQueryItem(name: "area", value: $0.rawValue)] }
        return part.url
    }

    func image(id: String, path: String, at index: Int) -> URL? {
        guard (1...128).contains(id.utf8.count), id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }), (0..<MediaLimit.count).contains(index),
              path == "/posts/\(id)/images/\(index)" || (index == 0 && path == "/posts/\(id)/image")
        else { return nil }
        var part = origin
        part.path = path
        return part.url
    }
}

typealias Transport = @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse)

public struct RemotePosts: PostStore {
    private let origin: APIOrigin
    private let token: String
    private let transport: Transport

    public init?(server: String, token: String) {
        self.init(server: server, token: token, transport: { try await BoundedHTTP.read($0, cap: $1) })
    }

    init?(server: String, token: String, transport: @escaping Transport) {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let origin = APIOrigin(server.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...512).contains(secret.utf8.count),
              secret.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        self.origin = origin; self.token = secret; self.transport = transport
    }

    public func feed(_ area: Area) async throws -> [Post] {
        let result = try await perform(request(url: origin.posts(area: area)), status: 200, cap: 256 * 1024)
        do {
            let rows = try ContractJSON.decoder().decode(Feed.self, from: result.0).items
            guard rows.count <= 20, rows.allSatisfy({ $0.area == area }) else { throw PostFailure.unreachable }
            return rows
        } catch { throw PostFailure.unreachable }
    }

    public func publish(area: Area, body: String, images: [Data]) async throws -> Post {
        let request = try publishRequest(area: area, body: body, images: images)
        do {
            let result = try await perform(request, status: 201, cap: 64 * 1024)
            let post = try ContractJSON.decoder().decode(Post.self, from: result.0)
            guard post.area == area else { throw PostFailure.uncertain }
            return post
        } catch let failure as PostFailure {
            switch failure {
            case .unauthorized, .rateLimited: throw failure
            case .rejected(let code) where [400, 413, 415, 422].contains(code): throw failure
            default: throw PostFailure.uncertain
            }
        } catch { throw PostFailure.uncertain }
    }

    public func image(for post: Post, at index: Int) async throws -> Data? {
        let paths = post.attachmentPaths
        guard paths.indices.contains(index), let url = origin.image(id: post.id, path: paths[index], at: index)
        else { return nil }
        let result = try await perform(request(url: url, accept: "image/jpeg"), status: 200, cap: MediaLimit.bytes)
        return result.1.mimeType?.lowercased() == "image/jpeg" && MediaLimit.isJPEG(result.0) ? result.0 : nil
    }

    func publishRequest(area: Area, body: String, images: [Data]) throws -> URLRequest {
        guard PostBody.valid(body), MediaLimit.valid(images) else { throw PostFailure.invalidInput }
        let body = PostBody.normalize(body)
        var result = try request(url: origin.posts())
        result.httpMethod = "POST"
        if !images.isEmpty {
            let boundary = "Elephant-\(UUID().uuidString)"
            result.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var encoded = Data()
            func append(_ string: String) { encoded.append(contentsOf: string.utf8) }
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"area\"\r\n\r\n\(area.rawValue)\r\n")
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"body\"\r\n\r\n\(body)\r\n")
            for (index, jpeg) in images.enumerated() {
                append("--\(boundary)\r\nContent-Disposition: form-data; name=\"images\"; filename=\"image-\(index).jpg\"\r\nContent-Type: image/jpeg\r\n\r\n")
                encoded.append(jpeg)
                append("\r\n")
            }
            append("--\(boundary)--\r\n")
            result.httpBody = encoded
        } else {
            result.setValue("application/json", forHTTPHeaderField: "Content-Type")
            result.httpBody = try JSONEncoder().encode(NewPost(area: area, body: body))
        }
        return result
    }

    private func request(url: URL?, accept: String = "application/json") throws -> URLRequest {
        guard let url else { throw PostFailure.invalidInput }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.httpShouldHandleCookies = false
        return request
    }

    private func perform(_ request: URLRequest, status: Int, cap: Int) async throws -> (Data, HTTPURLResponse) {
        let result: (Data, HTTPURLResponse)
        do { result = try await transport(request, cap) }
        catch { throw PostFailure.unreachable }
        if result.1.statusCode == 401 { throw PostFailure.unauthorized }
        if result.1.statusCode == 429 {
            throw PostFailure.rateLimited(Self.retryDate(result.1.value(forHTTPHeaderField: "Retry-After")))
        }
        guard result.1.statusCode == status else { throw PostFailure.rejected(result.1.statusCode) }
        guard result.0.count <= cap else { throw PostFailure.unreachable }
        return result
    }

    static func retryDate(_ field: String?, now: Date = Date()) -> Date? {
        guard let field else { return nil }
        let trimmed = field.trimmingCharacters(in: .whitespaces)
        if let seconds = Int(trimmed), seconds >= 0 {
            return now.addingTimeInterval(TimeInterval(seconds))
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return parser.date(from: trimmed)
    }

    private struct Feed: Decodable { let items: [Post] }
    private struct NewPost: Encodable { let area: Area; let body: String }
}

// One ephemeral delegate/session per request, with callbacks only on a serial queue.
private final class BoundedHTTP: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let cap: Int
    private var payload = Data()
    private var response: HTTPURLResponse?
    private let finish: CheckedContinuation<(Data, HTTPURLResponse), Error>

    private init(cap: Int, finish: CheckedContinuation<(Data, HTTPURLResponse), Error>) {
        self.cap = cap; self.finish = finish
    }

    static func read(_ request: URLRequest, cap: Int) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.urlCredentialStorage = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForResource = 25
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let receiver = BoundedHTTP(cap: cap, finish: continuation)
            let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: queue)
            session.dataTask(with: request).resume()
            session.finishTasksAndInvalidate()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse,
              response.expectedContentLength <= Int64(cap) else { completionHandler(.cancel); return }
        self.response = response
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= cap - payload.count else { dataTask.cancel(); return }
        payload.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error == nil, let response { finish.resume(returning: (payload, response)) }
        else { finish.resume(throwing: PostFailure.unreachable) }
    }
}
