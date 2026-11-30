import XCTest
@testable import OpenUsage

/// Covers merging `RetrieveUserQuotaSummary` bodies from both Cloud Code hosts: the lowest remaining
/// fraction per bucket wins across hosts, and both hosts are always asked.
final class AntigravityQuotaSummaryMergeTests: XCTestCase {
    private func used(_ line: MetricLine?) -> Double? {
        guard case .progress(_, let used, _, _, _, _, _)? = line else { return nil }
        return used
    }

    private let completeJSON = #"{"response":{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":1},{"bucketId":"gemini-weekly","remainingFraction":1},{"bucketId":"3p-5h","remainingFraction":1},{"bucketId":"3p-weekly","remainingFraction":1}]}]}}"#

    @MainActor
    private func makeProvider(routing: RoutingHTTPClient, deadline: Duration = .seconds(20)) -> AntigravityProvider {
        let inner = #"{"token":{"access_token":"ya29.kc","refresh_token":"1//r","expiry":"2099-01-01T00:00:00Z"}}"#
        return AntigravityProvider(
            authStore: AntigravityAuthStore(
                keychain: FakeKeychain("go-keyring-base64:" + Data(inner.utf8).base64EncodedString()),
                files: FakeFiles()
            ),
            usageClient: AntigravityUsageClient(lsHTTP: routing, http: routing, allHostsDeadline: deadline),
            dbUsageScanner: AntigravityDbUsageScanner(conversationsDirectories: { ["/nonexistent-antigravity-tests"] }),
            usesLanguageServer: false
        )
    }

    private static func sessionBody(fraction: Double, reset: String) -> String {
        #"{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":\#(fraction),"resetTime":"\#(reset)"}]}]}"#
    }

    private func resetsAt(_ line: MetricLine?) -> Date? {
        guard case .progress(_, _, _, _, let resetsAt, _, _)? = line else { return nil }
        return resetsAt
    }

    /// The production host has no usage record for an `agy` CLI login: every bucket reads full and
    /// resets one period from now.
    private let untrackedHostJSON = #"{"groups":[{"displayName":"Gemini Models","buckets":[{"bucketId":"gemini-weekly","window":"weekly","remainingFraction":1,"resetTime":"2026-12-07T14:22:34Z"},{"bucketId":"gemini-5h","window":"5h","remainingFraction":1,"resetTime":"2026-11-30T19:22:34Z"}]},{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","window":"weekly","remainingFraction":1,"resetTime":"2026-12-07T14:22:34Z"},{"bucketId":"3p-5h","window":"5h","remainingFraction":1,"resetTime":"2026-11-30T19:22:34Z"}]}]}"#

    /// The daily host, which the `agy` CLI uses, tracks the same login's usage.
    private let trackingHostJSON = #"{"groups":[{"displayName":"Gemini Models","buckets":[{"bucketId":"gemini-weekly","window":"weekly","remainingFraction":0,"resetTime":"2026-12-03T07:27:20Z"},{"bucketId":"gemini-5h","window":"5h","remainingFraction":1,"resetTime":"2026-11-30T19:19:49Z","disabled":true}]},{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","window":"weekly","remainingFraction":0.5,"resetTime":"2026-12-03T07:45:37Z"},{"bucketId":"3p-5h","window":"5h","remainingFraction":1}]}]}"#

    func testMergedSummariesKeepLowestRemainingFractionPerID() {
        let first = #"{"groups":[{"buckets":[{"bucketId":"gemini-5h"},{"bucketId":"3p-5h","remainingFraction":0.5}]}]}"#
        let second = #"{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":0.75},{"bucketId":"3p-5h","remainingFraction":0.1}]}]}"#
        let lines = AntigravityUsageMapper.parseQuotaSummaries([Data(first.utf8), Data("not json".utf8), Data(second.utf8)])
        XCTAssertEqual(lines?.map(\.label), ["Session", "Claude"])
        XCTAssertEqual(lines?.map { used($0) }, [25, 90])
        XCTAssertNil(AntigravityUsageMapper.parseQuotaSummaries([Data("{}".utf8)]))
    }

    /// Regression (30 Nov 2026): production answered all four buckets full, so the daily host's
    /// exhausted weekly quota never reached the card while `agy` refused requests.
    func testMergedSummariesShowTheHostThatTracksUsageInEitherOrder() {
        for bodies in [[untrackedHostJSON, trackingHostJSON], [trackingHostJSON, untrackedHostJSON]] {
            let lines = AntigravityUsageMapper.parseQuotaSummaries(bodies.map { Data($0.utf8) })
            XCTAssertEqual(lines?.map(\.label), ["Session", "Weekly", "Claude", "Claude Weekly"])
            XCTAssertEqual(lines?.map { used($0) }, [0, 100, 0, 50])
            XCTAssertEqual(resetsAt(lines?[1]), OpenUsageISO8601.date(from: "2026-12-03T07:27:20Z"))
            XCTAssertEqual(resetsAt(lines?[3]), OpenUsageISO8601.date(from: "2026-12-03T07:45:37Z"))
        }
    }

    @MainActor
    func testCloudCodeAsksBothHostsWhenProductionLooksComplete() async {
        let untracked = untrackedHostJSON
        let tracking = trackingHostJSON
        let routing = RoutingHTTPClient { request in
            guard request.url.path == AntigravityUsageClient.quotaSummaryPath else {
                return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
            let body = request.url.host == "cloudcode-pa.googleapis.com" ? untracked : tracking
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(body.utf8))
        }
        let snapshot = await makeProvider(routing: routing).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(snapshot.lines.filter { $0.label != "Usage Trend" }.map { used($0) }, [0, 100, 0, 50])
        XCTAssertEqual(
            Set(routing.requests.filter { $0.url.path == AntigravityUsageClient.quotaSummaryPath }.compactMap { $0.url.host }),
            ["cloudcode-pa.googleapis.com", "daily-cloudcode-pa.googleapis.com"]
        )
    }

    func testMergedSummariesTakeArgonFromTheFirstBodyThatHasIt() {
        let argon = { (fraction: Double) in
            #"{"groups":[{"displayName":"Gemini 4 Argon","buckets":[{"bucketId":"gemini-argon-wtu-weekly","window":"weekly","remainingFraction":\#(fraction)}]}]}"#
        }
        let lines = AntigravityUsageMapper.parseQuotaSummaries([Data(argon(0.6).utf8), Data(argon(0.1).utf8)])
        XCTAssertEqual(lines?.map(\.label), ["Argon Weekly"], "two hosts' Argon groups must not read as an ambiguous bucket")
        XCTAssertEqual(lines?.map { used($0) }, [40])
    }

    func testMergedSummariesKeepTheEarlierBodyOnATie() {
        let first = #"{"groups":[{"buckets":[{"bucketId":"3p-5h","remainingFraction":1,"resetTime":"2026-11-30T19:22:34Z"}]}]}"#
        let second = #"{"groups":[{"buckets":[{"bucketId":"3p-5h","remainingFraction":1}]}]}"#
        let lines = AntigravityUsageMapper.parseQuotaSummaries([Data(first.utf8), Data(second.utf8)])
        XCTAssertEqual(lines?.map { used($0) }, [0])
        XCTAssertEqual(resetsAt(lines?.first), OpenUsageISO8601.date(from: "2026-11-30T19:22:34Z"))
    }

    func testDuplicateBucketInsideOneBodyKeepsTheFirst() {
        let body = #"{"groups":[{"buckets":[{"bucketId":"3p-5h","remainingFraction":0.9},{"bucketId":"3p-5h","remainingFraction":0.1}]}]}"#
        XCTAssertEqual(AntigravityUsageMapper.parseQuotaSummary(Data(body.utf8))?.map { used($0) }, [10])
    }
    /// Each host waits until both requests have arrived, so a sequential client gets a 503 from the
    /// first host after the gate times out and the tie assertion fails instead of the test hanging.
    /// Production answers last; the tie must still keep production's bucket (host order, not arrival).
    @MainActor
    func testHostsAreAskedConcurrentlyAndTiesFollowHostOrder() async {
        let arrivals = ArrivalCounter()
        let dailyAnswered = ArrivalCounter()
        let production = Self.sessionBody(fraction: 0.5, reset: "2026-11-30T19:00:00Z")
        let daily = Self.sessionBody(fraction: 0.5, reset: "2026-11-30T18:00:00Z")
        let routing = RoutingHTTPClient { request in
            guard request.url.path == AntigravityUsageClient.quotaSummaryPath else {
                return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
            arrivals.arrive()
            guard await arrivals.waitFor(2, timeout: .seconds(2)) else {
                return HTTPResponse(statusCode: 503, headers: [:], body: Data())
            }
            guard request.url.host == "cloudcode-pa.googleapis.com" else {
                dailyAnswered.arrive()
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(daily.utf8))
            }
            // Production answers only after the daily reply has left its task.
            _ = await dailyAnswered.waitFor(1, timeout: .seconds(2))
            try await Task.sleep(for: .milliseconds(50))
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(production.utf8))
        }

        let snapshot = await makeProvider(routing: routing).refresh()
        let session = snapshot.lines.first { $0.label == "Session" }
        XCTAssertEqual(used(session), 50)
        XCTAssertEqual(resetsAt(session), OpenUsageISO8601.date(from: "2026-11-30T19:00:00Z"))
    }

    @MainActor
    func testStalledHostIsCancelledAtTheDeadline() async {
        let stalledCancelled = ArrivalCounter()
        let fast = Self.sessionBody(fraction: 0.75, reset: "2026-11-30T19:00:00Z")
        let slow = Self.sessionBody(fraction: 0.1, reset: "2026-11-30T18:00:00Z")
        let routing = RoutingHTTPClient { request in
            guard request.url.path == AntigravityUsageClient.quotaSummaryPath else {
                return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
            if request.url.host == "daily-cloudcode-pa.googleapis.com" {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    stalledCancelled.arrive()
                    throw error
                }
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(slow.utf8))
            }
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(fast.utf8))
        }

        let snapshot = await makeProvider(routing: routing, deadline: .milliseconds(500)).refresh()
        XCTAssertNil(snapshot.errorCategory)
        XCTAssertEqual(used(snapshot.lines.first { $0.label == "Session" }), 25,
                       "the stalled host's late answer must not be waited for")
        XCTAssertEqual(stalledCancelled.count, 1, "the stalled request must be cancelled at the deadline")
    }
}

/// Counts arrivals and lets a caller wait (polling, bounded) until enough have arrived.
private final class ArrivalCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var arrived = 0

    var count: Int { lock.withLock { arrived } }

    func arrive() {
        lock.withLock { arrived += 1 }
    }

    func waitFor(_ target: Int, timeout: Duration) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now + timeout
        while clock.now < end {
            if count >= target { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }
}
