//
//  RSSEventSourceTests.swift
//  osaurusTests
//
//  The RSS automation over a fake fetcher: the first check is a baseline,
//  later checks hand on unseen items oldest first under the per-check cap,
//  validators are sent back, 304 is quiet, items are durable-deduped
//  through the pipeline, and Run Now uses the newest item.
//

import Foundation
import Testing

@testable import OsaurusCore

actor FakeFeedFetcher: FeedFetching {
    struct Request: Equatable {
        var url: URL
        var etag: String?
        var lastModified: String?
    }

    private var responses: [FeedFetchResponse]
    private(set) var requests: [Request] = []

    init(_ responses: [FeedFetchResponse]) {
        self.responses = responses
    }

    func fetch(_ url: URL, etag: String?, lastModified: String?) async throws -> FeedFetchResponse {
        requests.append(Request(url: url, etag: etag, lastModified: lastModified))
        return responses.count > 1 ? responses.removeFirst() : responses[0]
    }

    static func rss(_ items: [(id: String, title: String)], etag: String? = nil) -> FeedFetchResponse {
        let body = items.map { "<item><title>\($0.title)</title><guid>\($0.id)</guid></item>" }.joined()
        let xml = "<rss version=\"2.0\"><channel><title>Feed</title>\(body)</channel></rss>"
        return FeedFetchResponse(
            data: Data(xml.utf8), contentType: "application/rss+xml", etag: etag, lastModified: "Mon, 12 Oct 2026")
    }
}

@MainActor
struct RSSEventSourceTests {
    private let url = URL(string: "https://example.com/feed.xml")!

    private func event(maxItems: Int = 20) -> OsaurusEvent {
        OsaurusEvent(
            name: "News", source: .rss(RSSSourceConfig(url: url.absoluteString, maxItemsPerTick: maxItems)),
            action: FakeSourceHost.agentAction())
    }

    private func driver(_ event: OsaurusEvent, _ fetcher: FakeFeedFetcher) -> RSSScopeDriver {
        RSSScopeDriver(
            event: event, config: event.source.rss!, url: url, fetcher: fetcher, onReport: { _ in }, onCursor: { _ in })
    }

    private func tick(_ driver: RSSScopeDriver, state: JSONValue?) async throws -> SourceTickResult {
        try await driver.tick(SourceTickContext(scope: "rss:test", state: state, isFirstTick: state == nil))
    }

    @Test func firstCheckIsABaselineThenNewItemsRunOldestFirst() async throws {
        let fetcher = FakeFeedFetcher([
            FakeFeedFetcher.rss([("b", "B"), ("a", "A")], etag: "v1"),
            FakeFeedFetcher.rss([("d", "D"), ("c", "C"), ("b", "B"), ("a", "A")], etag: "v2"),
        ])
        let event = event()
        let driver = driver(event, fetcher)

        let first = try await tick(driver, state: nil)
        #expect(first.occurrences.isEmpty, "turning a feed on does not replay its back catalog")
        let baseline = try #require(first.state)
        #expect(try baseline.decoded(as: RSSFeedState.self).seenIds == ["b", "a"])

        let second = try await tick(driver, state: baseline)
        #expect(second.occurrences.map(\.dedupeKey) == ["rss:c", "rss:d"])
        let occurrence = try #require(second.occurrences.first)
        #expect(occurrence.isExternal)
        #expect(occurrence.eventId == event.id)
        #expect(occurrence.payload.value(atPath: "feed.item.title")?.stringValue == "C")
        #expect(occurrence.payload.value(atPath: "feed.title")?.stringValue == "Feed")
        #expect(occurrence.payload.value(atPath: "feed.url")?.stringValue == url.absoluteString)
        #expect(occurrence.payload.value(atPath: "text")?.stringValue == "C")

        let requests = await fetcher.requests
        #expect(requests[0].etag == nil)
        #expect(requests[1].etag == "v1", "the stored validator is sent back")
        #expect(requests[1].lastModified == "Mon, 12 Oct 2026")
    }

    @Test func notModifiedIsQuietAndKeepsTheState() async throws {
        let fetcher = FakeFeedFetcher([FeedFetchResponse(data: nil, etag: "v1")])
        let state = try JSONValue(encoding: RSSFeedState(etag: "v1", seenIds: ["a"]))
        let result = try await tick(driver(event(), fetcher), state: state)
        #expect(result.occurrences.isEmpty)
        #expect(result.state == nil)
    }

    @Test func aBurstIsCappedToTheNewestItems() async throws {
        let items = (1 ... 6).reversed().map { (id: "i\($0)", title: "Item \($0)") }
        let fetcher = FakeFeedFetcher([FakeFeedFetcher.rss(items)])
        let state = try JSONValue(encoding: RSSFeedState(seenIds: ["i0"]))
        let result = try await tick(driver(event(maxItems: 2), fetcher), state: state)
        #expect(result.occurrences.map(\.dedupeKey) == ["rss:i5", "rss:i6"])
        let next = try #require(result.state).decoded(as: RSSFeedState.self)
        #expect(Set(next.seenIds).isSuperset(of: ["i1", "i2", "i3", "i4", "i5", "i6", "i0"]))
    }

    @Test func seenIdsAreCapped() {
        let items = (0 ..< 600).map {
            FeedItem(id: "n\($0)", title: "", link: nil, published: nil, author: nil, summary: "", content: nil, categories: [])
        }
        let (_, state) = RSSFeedState.advance(
            RSSFeedState(seenIds: ["old"]), feed: FeedDocument(title: "", items: items), limit: 10, etag: nil,
            lastModified: nil)
        #expect(state.seenIds.count == RSSFeedState.maxSeenIds)
        #expect(state.seenIds.first == "n0")
    }

    @Test func anotherAddressStartsOverInsteadOfReplayingIt() async throws {
        let fetcher = FakeFeedFetcher([FakeFeedFetcher.rss([("x", "X")], etag: "new")])
        let state = try JSONValue(encoding: RSSFeedState(etag: "v1", seenIds: ["a"], url: "https://old.example.com/f"))
        let result = try await tick(driver(event(), fetcher), state: state)
        #expect(result.occurrences.isEmpty)
        #expect(await fetcher.requests.first?.etag == nil, "the old feed's validator is not sent")
        #expect(try #require(result.state).decoded(as: RSSFeedState.self).url == url.absoluteString)
    }

    @Test func reconcileRunsOneScopePerUsableEnabledFeed() async {
        let fake = FakeSourceHost()
        let source = RSSEventSource(host: fake.host)
        let good = event()
        var off = event()
        off.isEnabled = false
        let broken = OsaurusEvent(
            name: "Broken", source: .rss(RSSSourceConfig(url: "file:///etc/hosts")),
            action: FakeSourceHost.agentAction())

        fake.isStarted = false
        await source.reconcile([good])
        #expect(fake.registered.isEmpty, "nothing polls before the engine starts")

        fake.isStarted = true
        await source.reconcile([good, off, broken])
        #expect(fake.registered[RSSEventSource.ownerPrefix]?.map(\.key) == [RSSEventSource.scopeKey(good.id)])
        #expect(fake.registered[RSSEventSource.ownerPrefix]?.first?.target == url.absoluteString)
        #expect(fake.statuses[broken.id]?.lastError == RSSEventSource.invalidURLMessage)

        source.forget(good.id)
        #expect(fake.cleared == [RSSEventSource.scopeKey(good.id)])
    }

    @Test func runNowUsesTheNewestItem() async {
        let fake = FakeSourceHost()
        let source = RSSEventSource(host: fake.host)
        source.fetcher = FakeFeedFetcher([FakeFeedFetcher.rss([("2", "Newest"), ("1", "Older")])])
        let event = event()
        let sample = await source.sample(for: event)
        #expect(sample?.value(atPath: "feed.item.title")?.stringValue == "Newest")
        let result = await source.fireNow(event, sample: sample)
        #expect(result.accepted)
        #expect(fake.submitted.first?.trigger == .manual)
        #expect(fake.submitted.first?.isExternal == true)
        #expect(fake.submitted.first?.summary["item_id"] == "2")
    }
}

/// The real fetcher against a `URLProtocol`, so nothing leaves the process.
@Suite(.serialized)
struct FeedFetcherTests {
    private let url = URL(string: "https://feeds.invalid/feed.xml")!

    private var fetcher: URLSessionFeedFetcher { URLSessionFeedFetcher(protocolClasses: [StubFeedProtocol.self]) }

    @Test func sendsValidatorsAndReadsTheAnswer() async throws {
        StubFeedProtocol.answer(200, ["ETag": "v2", "Content-Type": "application/rss+xml"], "<rss/>")
        let response = try await fetcher.fetch(url, etag: "v1", lastModified: "Mon")
        #expect(response.data == Data("<rss/>".utf8))
        #expect(response.etag == "v2")
        #expect(StubFeedProtocol.lastRequest?.value(forHTTPHeaderField: "If-None-Match") == "v1")
        #expect(StubFeedProtocol.lastRequest?.value(forHTTPHeaderField: "If-Modified-Since") == "Mon")
    }

    @Test func notModifiedKeepsTheValidators() async throws {
        StubFeedProtocol.answer(304, [:], "")
        let response = try await fetcher.fetch(url, etag: "v1", lastModified: nil)
        #expect(response.data == nil)
        #expect(response.etag == "v1")
    }

    @Test func errorsAndOversizedBodiesThrow() async {
        StubFeedProtocol.answer(500, [:], "no")
        await #expect(throws: FeedFetchError.httpStatus(500)) {
            _ = try await fetcher.fetch(url, etag: nil, lastModified: nil)
        }
        StubFeedProtocol.answer(200, [:], String(repeating: "x", count: URLSessionFeedFetcher.maxBytes + 1))
        await #expect(throws: FeedFetchError.tooLarge) {
            _ = try await fetcher.fetch(url, etag: nil, lastModified: nil)
        }
    }

    @Test func onlyHTTPAddressesAreFetchedOrFollowed() async {
        for other in ["file:///etc/hosts", "ftp://example.com/f", "data:text/xml,<rss/>"] {
            await #expect(throws: FeedFetchError.unsupportedURL) {
                _ = try await fetcher.fetch(URL(string: other)!, etag: nil, lastModified: nil)
            }
            #expect(!FeedRedirectGuard.allows(URL(string: other)))
        }
        #expect(FeedRedirectGuard.allows(URL(string: "http://example.com/feed")))
    }
}

final class StubFeedProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var lastRequest: URLRequest?

    static func answer(_ status: Int, _ headers: [String: String], _ body: String) {
        self.status = status
        self.headers = headers
        self.body = Data(body.utf8)
        lastRequest = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lastRequest = request
        let response = HTTPURLResponse(
            url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct FeedBodyLimitTests {
    private func bytes(_ count: Int) -> AsyncStream<UInt8> {
        AsyncStream { continuation in
            for _ in 0 ..< count { continuation.yield(0x61) }
            continuation.finish()
        }
    }

    @Test func aBodyAtTheLimitIsRead() async throws {
        let data = try await URLSessionFeedFetcher.read(bytes(64), expectedLength: -1, limit: 64)
        #expect(data.count == 64)
    }

    @Test func aBodyPastTheLimitStopsReading() async {
        await #expect(throws: FeedFetchError.tooLarge) {
            _ = try await URLSessionFeedFetcher.read(bytes(65), expectedLength: -1, limit: 64)
        }
    }

    @Test func aDeclaredLengthPastTheLimitIsRefusedUpFront() async {
        await #expect(throws: FeedFetchError.tooLarge) {
            _ = try await URLSessionFeedFetcher.read(bytes(0), expectedLength: 65, limit: 64)
        }
    }
}

@Suite("Feed address (Intel)")
struct FeedAddressTests {
    @Test(arguments: [
        ("http://example.com/feed.xml?a=1", "https://example.com/feed.xml?a=1"),
        ("http://example.com:80/feed", "https://example.com/feed"),
        ("https://example.com/feed", "https://example.com/feed"),
        ("http://example.com:8080/feed", "http://example.com:8080/feed"),
        ("http://localhost/feed", "http://localhost/feed"),
        ("http://nas.local/feed", "http://nas.local/feed"),
        ("http://192.168.0.10/feed", "http://192.168.0.10/feed"),
        ("http://[::1]/feed", "http://[::1]/feed"),
    ])
    func plainHTTPIsUpgradedForDomainNames(from: String, to: String) throws {
        #expect(URLSessionFeedFetcher.secured(try #require(URL(string: from))).absoluteString == to)
    }
}
