@testable import ElephantCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest

final class ContractTests: XCTestCase {
    private let text = "우리 동네 산책길에 꽃이 피었어요."
    private let exampleJPEG = Data([0xff, 0xd8, 0xff, 0xd9])

    func testSharedUnicodeFixtures() throws {
        struct Fixture: Decodable {
            struct Case: Decodable { let name, input: String; let expectedCount: Int; let valid: Bool }
            let body_cases: [Case]
        }
        let file = try XCTUnwrap(Bundle.module.url(forResource: "api-fixtures", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file))
        XCTAssertEqual(fixture.body_cases.count, 9)
        for item in fixture.body_cases {
            XCTAssertEqual(PostBody.count(item.input), item.expectedCount, item.name)
            XCTAssertEqual(PostBody.valid(item.input), item.valid, item.name)
        }
        XCTAssertEqual(PostBody.normalize("\u{85} \t가  나\u{202F}"), "가  나")
    }

    func testSecureOriginAndExactImagePath() throws {
        for input in ["http://api.example.com", "https://api.example.com/base", "https://u:p@api.example.com",
                      "https://api.example.com?token=x", "https://api.example.com#fragment"] {
            XCTAssertNil(APIOrigin(input), input)
        }
        let origin = try XCTUnwrap(APIOrigin("https://api.example.com:8443/"))
        XCTAssertEqual(origin.posts(area: .sillim)?.absoluteString, "https://api.example.com:8443/posts?area=sillim")
        XCTAssertEqual(origin.image(id: "demo-1", path: "/posts/demo-1/image")?.host, "api.example.com")
        for input in ["//elsewhere.example/image", "/posts/demo-1/image?query=y", "/posts/other/image",
                      "/posts/demo-1/../image", "https://api.example.com/posts/demo-1/image", "/posts/%64emo-1/image"] {
            XCTAssertNil(origin.image(id: "demo-1", path: input), input)
        }
        XCTAssertNil(RemotePosts(server: "https://api.example.com", token: "x\r\ny"))
    }

    func testJSONAndMultipartRequestShapes() throws {
        let remote = try XCTUnwrap(RemotePosts(server: "https://api.example.com", token: "fixture"))
        let json = try remote.publishRequest(area: .sillim, body: "\t" + text, jpeg: nil)
        XCTAssertEqual(json.httpMethod, "POST")
        XCTAssertEqual(json.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        XCTAssertEqual(json.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(json.httpBody)) as? [String: String])
        XCTAssertEqual(payload, ["area": "sillim", "body": text])

        let multipart = try remote.publishRequest(area: .bongcheon, body: text, jpeg: exampleJPEG)
        XCTAssertTrue(try XCTUnwrap(multipart.value(forHTTPHeaderField: "Content-Type")).hasPrefix("multipart/form-data; boundary="))
        let buffer = try XCTUnwrap(multipart.httpBody)
        let fields = String(decoding: buffer, as: UTF8.self)
        XCTAssertTrue(fields.contains("name=\"area\"\r\n\r\nbongcheon"))
        XCTAssertTrue(fields.contains("name=\"body\"\r\n\r\n" + text))
        XCTAssertEqual(fields.components(separatedBy: "filename=\"image.jpg\"").count, 2)
        XCTAssertNotNil(buffer.range(of: exampleJPEG))
        XCTAssertThrowsError(try remote.publishRequest(area: .sillim, body: text, jpeg: Data(repeating: 0, count: MediaLimit.bytes + 1)))
    }

    func testDemoPublishesOnlyInChosenArea() async throws {
        let demo = DemoPosts()
        let created = try await demo.publish(area: .sillim, body: text, jpeg: exampleJPEG)
        let sillim = try await demo.feed(.sillim)
        let bongcheon = try await demo.feed(.bongcheon)
        let photo = try await demo.image(for: created)
        XCTAssertEqual(sillim.first?.id, created.id)
        XCTAssertFalse(bongcheon.contains { $0.id == created.id })
        XCTAssertEqual(photo, exampleJPEG)
    }

    func testRemoteReadsSharedFixtureAndRejectsCrossArea() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "api-fixtures", withExtension: "json"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let feeds = try XCTUnwrap(json["feedByArea"] as? [String: Any])
        let payload = try JSONSerialization.data(withJSONObject: XCTUnwrap(feeds["sillim"]))
        let remote = try XCTUnwrap(RemotePosts(server: "https://api.example.com", token: "fixture") { request, cap in
            XCTAssertGreaterThanOrEqual(cap, payload.count)
            return (payload, try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])))
        })
        let items = try await remote.feed(.sillim)
        XCTAssertEqual(items.map(\.id), ["demo-003", "demo-002"])
        do { _ = try await remote.feed(.bongcheon); XCTFail("cross-area response accepted") }
        catch { XCTAssertEqual(error as? PostFailure, .unreachable) }
    }

    func testRetryAfterUsesSecondsOrHTTPDate() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(RemotePosts.retryDate("60", now: now), now.addingTimeInterval(60))
        XCTAssertEqual(RemotePosts.retryDate("Thu, 01 Jan 1970 00:00:30 GMT", now: now), now.addingTimeInterval(30))
        XCTAssertNil(RemotePosts.retryDate("-1", now: now))
    }

    func testAmbiguousPublishFailsWithoutRetry() async throws {
        let calls = Calls()
        let remote = try XCTUnwrap(RemotePosts(server: "https://api.example.com", token: "fixture") { _, _ in
            await calls.increment()
            throw URLError(.timedOut)
        })
        do { _ = try await remote.publish(area: .sillim, body: text, jpeg: nil); XCTFail("unexpected success") }
        catch { XCTAssertEqual(error as? PostFailure, .uncertain) }
        let attempts = await calls.number
        XCTAssertEqual(attempts, 1)
    }
}

private actor Calls {
    private(set) var number = 0
    func increment() { number += 1 }
}
