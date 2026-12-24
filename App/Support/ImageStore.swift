import AurralKit
import ImageIO
import Observation
import SwiftUI

/// Album art, decoded at the size it's shown so a long grid stays small in memory.
@Observable
final class ImageStore {
    enum Size: Int {
        /// For blurred backgrounds.
        case tiny = 48
        case grid = 600
        case large = 1480
    }

    @ObservationIgnored var client: AurralClient?
    @ObservationIgnored private var cache = NSCache<NSString, CGImage>()
    @ObservationIgnored private var requests: [String: Task<CGImage?, Never>] = [:]

    init() {
        cache.totalCostLimit = 150_000_000
    }

    func cached(_ path: String, size: Size) -> CGImage? {
        cache.object(forKey: key(path, size) as NSString)
    }

    func image(_ path: String, size: Size) async -> CGImage? {
        if let image = cached(path, size: size) { return image }
        let key = key(path, size)
        if let request = requests[key] { return await request.value }
        guard let request = client?.imageRequest(path) else { return nil }
        let task = Task { await Self.load(request, pixels: size.rawValue) }
        requests[key] = task
        let image = await task.value
        requests[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }

    func reset() {
        client = nil
        cache.removeAllObjects()
        URLCache.shared.removeAllCachedResponses()
    }

    private func key(_ path: String, _ size: Size) -> String { "\(size.rawValue) \(path)" }

    @concurrent
    nonisolated private static func load(_ request: URLRequest, pixels: Int) async -> CGImage? {
        guard let (data, response) = try? await URLSession.shared.data(for: request, delegate: KeepsSession()),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}

/// Aurral sends some pictures elsewhere, and the session mustn't follow.
nonisolated private final class KeepsSession: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        var request = request
        let from = response.url
        if request.url?.host() != from?.host() || request.url?.port != from?.port || request.url?.scheme != from?.scheme {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}
