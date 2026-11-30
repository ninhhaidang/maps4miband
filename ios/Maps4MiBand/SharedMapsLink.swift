import Foundation
import Navigator

enum SharedMapsLink: Equatable {
    case destination(Destination)
    case search(String)

    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { "Không đọc được điểm đến. Hãy chia sẻ một địa điểm từ Apple Maps hoặc Google Maps." }
    }

    static func url(in content: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return detector?.matches(in: content, range: NSRange(content.startIndex..., in: content))
            .compactMap(\.url).first(where: isMapsURL)
    }

    static func resolve(_ url: URL) async throws -> Self {
        if let link = parse(url) { return link }
        guard isMapsURL(url),
              ["maps.app.goo.gl", "goo.gl", "maps.apple", "maps.apple.com"].contains(url.host?.lowercased()),
              url.path.hasPrefix("/maps/") || url.path.hasPrefix("/p/") || url.host == "maps.app.goo.gl" else {
            throw Failure.unsupported
        }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request, delegate: Redirects())
        guard let finalURL = response.url, let link = parse(finalURL) else { throw Failure.unsupported }
        return link
    }

    static func parse(_ url: URL) -> Self? {
        guard isMapsURL(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = parts.queryItems ?? []
        func query(_ key: String) -> String? {
            items.first(where: { $0.name == key })?.value?
                .replacingOccurrences(of: "+", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let apple = parts.host?.lowercased().hasSuffix("apple.com") == true || parts.host?.lowercased() == "maps.apple"
        let path = parts.path.split(separator: "/").map { $0.replacingOccurrences(of: "+", with: " ") }
        let place = path.drop(while: { $0 != "place" && $0 != "search" }).dropFirst().first
        let address = query("address") ?? ""
        let name = query("name") ?? query("q") ?? place
        let inputs = apple ? [query("coordinate"), query("ll"), query("q")]
                           : [query("query"), query("q"), query("destination"), place]
        let encodedPoint = parts.path.firstMatch(of: #/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/#)
            .map { "\($0.1),\($0.2)" }
        if let point = (inputs + [encodedPoint]).compactMap({ $0 }).compactMap(Point.init(parsing:)).first {
            let pin = Destination.pin(point)
            let title = name.flatMap { Point(parsing: $0) == nil && !$0.isEmpty ? $0 : nil }
            return .destination(Destination(name: title ?? pin.name, address: address.isEmpty ? pin.address : address,
                                            point: point))
        }
        let text = [apple ? address : nil, query("query"), name, query("destination")]
            .compactMap { $0 }.first { !$0.isEmpty && !$0.hasPrefix("@") }
        return text.map(Self.search)
    }

    private static func isMapsURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil else { return false }
        switch url.host?.lowercased() {
        case "maps.apple.com", "maps.apple", "maps.app.goo.gl", "maps.google.com", "maps.google.com.vn":
            return true
        case "google.com", "www.google.com", "google.com.vn", "www.google.com.vn", "goo.gl":
            return url.path == "/maps" || url.path.hasPrefix("/maps/")
        default:
            return false
        }
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map(SharedMapsLink.isMapsURL) == true ? request : nil)
        }
    }
}
