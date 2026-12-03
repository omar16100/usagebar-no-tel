import XCTest
@testable import OpenUsage

@MainActor
final class AntigravityCLIQuotaTests: XCTestCase {
    private let partialSummary = #"{"groups":[{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-5h","remainingFraction":1},{"bucketId":"3p-weekly","remainingFraction":0.5}]}]}"#
    private let depletedQuota = #"{"buckets":[{"modelId":"gemini-3-flash","remainingFraction":0,"resetTime":"2026-12-03T07:27:20Z"},{"modelId":"claude-sonnet-5-5-high","remainingFraction":1}]}"#

    private func provider(http: RoutingHTTPClient, usesKeychain: Bool = false) -> AntigravityProvider {
        let path = "/test/antigravity-token"
        let raw = #"{"auth_method":"consumer","token":{"access_token":"test-access","refresh_token":"test-refresh","expiry":"2099-01-01T00:00:00Z"}}"#
        return AntigravityProvider(
            authStore: AntigravityAuthStore(
                keychain: FakeKeychain(usesKeychain ? raw : nil), files: FakeFiles([path: raw]),
                credentialSource: usesKeychain ? .keychain : .tokenFile(path), cachePath: "/test/auth-cache.json"
            ),
            usageClient: AntigravityUsageClient(
                lsHTTP: http, http: http,
                cloudCodeBaseURLs: usesKeychain ? AntigravityUsageClient.cloudCodeURLs : AntigravityUsageClient.cliCloudCodeURLs
            ),
            discovery: LanguageServerDiscovery(processRunner: EmptyProcessRunner()),
            dbUsageScanner: AntigravityDbUsageScanner(conversationsDirectories: { ["/nonexistent-antigravity-tests"] }),
            usesLanguageServer: false
        )
    }

    func testPartialCLISummaryUsesDepletedCLIQuotaWithoutIDEQuota() async throws {
        let summary = partialSummary
        let quota = depletedQuota
        let http = RoutingHTTPClient { request in
            if request.url.host == "cloudcode-pa.googleapis.com" {
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":1},{"bucketId":"gemini-weekly","remainingFraction":1}]}]}"#.utf8))
            }
            let body: String
            switch request.url.path {
            case AntigravityUsageClient.quotaSummaryPath: body = summary
            case AntigravityUsageClient.retrieveQuotaPath: body = quota
            case AntigravityUsageClient.loadCodeAssistPath: body = #"{"paidTier":{"id":"g1-pro-tier"}}"#
            default: return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(body.utf8))
        }
        let snapshot = await provider(http: http).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.plan, "Pro")
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Claude", "Claude Weekly"])
        let line = try XCTUnwrap(snapshot.lines.first)
        guard case .progress(_, let used, _, _, let resetsAt, let duration, _) = line else {
            return XCTFail("Expected a progress line")
        }
        XCTAssertEqual(used, 100)
        XCTAssertEqual(resetsAt, OpenUsageISO8601.date(from: "2026-12-03T07:27:20Z"))
        XCTAssertNil(duration)
        XCTAssertTrue(http.requests.allSatisfy { $0.url.host == "daily-cloudcode-pa.googleapis.com" })
    }

    func testKeychainConsumerUsesDailyModelQuotaWhenSummaryOmitsGemini() async throws {
        let summary = partialSummary
        let http = RoutingHTTPClient { request in
            let body: String
            switch request.url.path {
            case AntigravityUsageClient.quotaSummaryPath: body = summary
            case AntigravityUsageClient.retrieveQuotaPath:
                body = request.url.host == "daily-cloudcode-pa.googleapis.com"
                    ? #"{"buckets":[{"modelId":"gemini-4-hydrogen-sonar","remainingFraction":0.20744483,"resetTime":"2026-12-08T06:18:27Z"}]}"#
                    : #"{"buckets":[{"modelId":"gemini-4-hydrogen-sonar","remainingFraction":1}]}"#
            case AntigravityUsageClient.loadCodeAssistPath: body = #"{"paidTier":{"id":"g1-pro-tier"}}"#
            default: return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(body.utf8))
        }
        let snapshot = await provider(http: http, usesKeychain: true).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Claude", "Claude Weekly"])
        let line = try XCTUnwrap(snapshot.lines.first)
        guard case .progress(_, let used, _, _, let resetsAt, let duration, _) = line else {
            return XCTFail("Expected a progress line")
        }
        XCTAssertEqual(used, 79)
        XCTAssertEqual(resetsAt, OpenUsageISO8601.date(from: "2026-12-08T06:18:27Z"))
        XCTAssertNil(duration)
        let requests = http.requests.filter { $0.url.path == AntigravityUsageClient.retrieveQuotaPath }
        XCTAssertEqual(requests.map { $0.url.host }, ["daily-cloudcode-pa.googleapis.com"])
        XCTAssertEqual(requests.first?.headers["User-Agent"], AntigravityUsageClient.clientUserAgent)
    }

    func testKeychainConsumerKeepsGeminiUnknownWhenDailyModelQuotaFails() async {
        let summary = partialSummary
        let http = RoutingHTTPClient { request in
            if request.url.path == AntigravityUsageClient.quotaSummaryPath {
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(summary.utf8))
            }
            if request.url.host == "cloudcode-pa.googleapis.com" {
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"buckets":[{"modelId":"gemini-3-flash","remainingFraction":1}]}"#.utf8))
            }
            return HTTPResponse(statusCode: 503, headers: [:], body: Data())
        }
        let snapshot = await provider(http: http, usesKeychain: true).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Claude", "Claude Weekly"])
        let requests = http.requests.filter { $0.url.path == AntigravityUsageClient.retrieveQuotaPath }
        XCTAssertEqual(requests.map { $0.url.host }, ["daily-cloudcode-pa.googleapis.com"])
    }

    func testCompleteKeychainSummaryDoesNotRequestModelQuota() async {
        let http = RoutingHTTPClient { _ in
            HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":0.8}]}]}"#.utf8))
        }
        let snapshot = await provider(http: http, usesKeychain: true).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session"])
        XCTAssertFalse(http.requests.contains { $0.url.path == AntigravityUsageClient.retrieveQuotaPath })
    }

    func testMissingOrInvalidGeminiFractionDoesNotCreateQuota() {
        for body in [
            #"{"buckets":[{"modelId":"gemini-3-flash","resetTime":"2026-12-03T07:27:20Z"}]}"#,
            #"{"buckets":[{"modelId":"gemini-3-flash","remainingFraction":-1}]}"#,
            #"{"buckets":[{"modelId":"gemini-3-flash","remainingFraction":2}]}"#,
            #"{"buckets":[{"modelId":"gemini-4-argon","remainingFraction":0},{"modelId":"claude-sonnet","remainingFraction":1}]}"#,
            #"{"buckets":[]}"#, "not json"
        ] {
            XCTAssertNil(AntigravityUsageMapper.parseCLIGeminiQuota(Data(body.utf8)))
        }
    }

    func testExplicitQuotaPreservesPartialAvailability() throws {
        let body = #"{"buckets":[{"modelId":"gemini-3-flash","remainingFraction":0.75},{"modelId":"gemini-3.1-flash-lite","remainingFraction":0.5}]}"#
        let line = try XCTUnwrap(AntigravityUsageMapper.parseCLIGeminiQuota(Data(body.utf8)))
        guard case .progress(_, let used, _, _, _, let duration, _) = line else {
            return XCTFail("Expected a progress line")
        }
        XCTAssertEqual(used, 50)
        XCTAssertNil(duration)
    }

    func testCompleteCLISummaryDoesNotRequestModelQuota() async {
        let http = RoutingHTTPClient { _ in
            HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":0.8},{"bucketId":"gemini-weekly","remainingFraction":0.7},{"bucketId":"3p-5h","remainingFraction":1},{"bucketId":"3p-weekly","remainingFraction":0.5}]}]}"#.utf8))
        }
        let snapshot = await provider(http: http).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Weekly", "Claude", "Claude Weekly"])
        XCTAssertFalse(http.requests.contains { $0.url.path == AntigravityUsageClient.retrieveQuotaPath })
        XCTAssertTrue(http.requests.allSatisfy { $0.url.host == "daily-cloudcode-pa.googleapis.com" })
    }

    func testCLIOutageDoesNotUseIDEQuota() async {
        let http = RoutingHTTPClient { _ in
            HTTPResponse(statusCode: 503, headers: [:], body: Data())
        }
        let snapshot = await provider(http: http).refresh()
        XCTAssertNotNil(snapshot.errorCategory)
        XCTAssertTrue(http.requests.allSatisfy { $0.url.host == "daily-cloudcode-pa.googleapis.com" })
    }

    func testMissingModelQuotaKeepsGeminiUnknown() async {
        let summary = partialSummary
        let http = RoutingHTTPClient { request in
            if request.url.path == AntigravityUsageClient.quotaSummaryPath {
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(summary.utf8))
            }
            return HTTPResponse(statusCode: 503, headers: [:], body: Data())
        }
        let snapshot = await provider(http: http).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Claude", "Claude Weekly"])
    }
}
