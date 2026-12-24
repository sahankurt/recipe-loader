import Foundation

/// Hands out request slots so that no host is asked more often than once per interval,
/// across every source in the app.
actor HostThrottle {
    static let shared = HostThrottle()
    private var nextFreeSlot: [String: Date] = [:]

    /// Reserves the next free slot for `host` and returns how long the caller must wait for it.
    func reserveSlot(host: String, interval: TimeInterval, now: Date = Date()) -> TimeInterval {
        let slot = max(now, nextFreeSlot[host] ?? now)
        nextFreeSlot[host] = slot.addingTimeInterval(interval)
        return slot.timeIntervalSince(now)
    }
}

/// Plain, anonymous, polite GET requests. No cookies, no credentials, nothing personal.
struct HTTP: Sendable {
    static let userAgent = "RecipeLoader/1.0 (personal use)"
    static let timeout: TimeInterval = 20
    static let minimumIntervalPerHost: TimeInterval = 1
    private static let nanosecondsPerSecond = 1_000_000_000.0

    let session: URLSession

    func get(_ url: URL, accept: String) async throws -> Data {
        guard url.scheme == "https", let host = url.host else { throw URLError(.badURL) }
        let wait = await HostThrottle.shared.reserveSlot(host: host, interval: Self.minimumIntervalPerHost)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * Self.nanosecondsPerSecond)) }

        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(status) else { throw RecipeSourceError.http(status) }
        return data
    }
}
