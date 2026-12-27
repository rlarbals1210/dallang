import Foundation
import ImageIO

/// Downloads Spotify's cover for the AppleScript fallback, where Spotify only
/// gives an address. Normally the cover comes with Now Playing, shown as is.
/// One instance per request; URLSession delivers the callbacks on a serial queue.
final class ArtworkDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit = 10 * 1024 * 1024
    private var buffer = Data()
    private var rejected = false
    private var continuation: CheckedContinuation<Data?, Never>?
    private let startLock = NSLock()
    private var started = false
    private var cancelled = false

    // Cancellation can arrive before the continuation is installed.
    private func start(_ task: URLSessionTask, _ reply: CheckedContinuation<Data?, Never>) {
        startLock.lock()
        defer { startLock.unlock() }
        guard !cancelled else { reply.resume(returning: nil); return }
        continuation = reply
        started = true
        task.resume()
    }

    private func cancel(_ task: URLSessionTask) {
        startLock.lock()
        defer { startLock.unlock() }
        cancelled = true
        if started { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let valid = (response as? HTTPURLResponse)?.statusCode == 200 &&
            response.url.map(Self.allowed) == true && response.expectedContentLength <= limit
        rejected = !valid
        completionHandler(valid ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !rejected, data.count <= limit - buffer.count else {
            rejected = true
            dataTask.cancel()
            return
        }
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        continuation?.resume(returning: error == nil && !rejected ? buffer : nil)
        continuation = nil
    }

    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["i.scdn.co", "mosaic.scdn.co"].contains(host)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(Self.allowed) == true ? request : nil)
    }

    static func fetch(_ url: URL) async -> CGImage? {
        guard allowed(url) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 10
        let delegate = ArtworkDownload()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url)
        let received: Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                delegate.start(task, continuation)
            }
        } onCancel: {
            delegate.cancel(task)
        }
        guard let data = received, !Task.isCancelled else { return nil }
        return thumbnail(data)
    }

    static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 40_000_000 / height else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ] as CFDictionary)
    }
}
