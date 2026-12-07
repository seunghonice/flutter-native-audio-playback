import Foundation
import ImageIO
import MediaPlayer
import UIKit

private func validArtworkURL(_ value: String?) -> URL? {
    guard let value,
          let components = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
          let scheme = components.scheme?.lowercased(),
          ["http", "https"].contains(scheme),
          components.host?.isEmpty == false else { return nil }
    return components.url
}

private func isValidArtworkResponse(_ response: URLResponse) -> Bool {
    guard let httpResponse = response as? HTTPURLResponse,
          (200..<300).contains(httpResponse.statusCode),
          validArtworkURL(response.url?.absoluteString) != nil else { return false }
    return true
}

private final class ArtworkDownloadOperation: NSObject, URLSessionDataDelegate {
    private let request: URLRequest
    private let maximumBytes: Int
    private let completion: (Data?) -> Void
    private let delegateQueue: OperationQueue
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: delegateQueue)
    private lazy var task = session.dataTask(with: request)
    private var responseIsValid = false
    private var responseData = Data()
    private var isFinished = false

    init(
        request: URLRequest,
        maximumBytes: Int,
        completion: @escaping (Data?) -> Void
    ) {
        self.request = request
        self.maximumBytes = maximumBytes
        self.completion = completion
        delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.name = "io.github.seunghonice.native_audio_playback.artwork-download"
        super.init()
    }

    func start() {
        task.resume()
    }

    func cancel() {
        task.cancel()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard isValidArtworkResponse(response),
              response.expectedContentLength < 0 || response.expectedContentLength <= Int64(maximumBytes) else {
            responseIsValid = false
            completionHandler(.cancel)
            return
        }

        responseIsValid = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !isFinished, responseIsValid else {
            dataTask.cancel()
            return
        }

        guard data.count <= maximumBytes - responseData.count else {
            responseIsValid = false
            dataTask.cancel()
            return
        }

        responseData.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !isFinished else { return }
        isFinished = true
        let finalResponseIsValid = task.response.map(isValidArtworkResponse) ?? false
        let result = error == nil && responseIsValid && finalResponseIsValid
            ? responseData
            : nil
        completion(result)
        responseData.removeAll(keepingCapacity: false)
        session.finishTasksAndInvalidate()
    }
}

/// 잠금화면 / 제어 센터에 표시할 재생 정보를 관리한다.
final class NowPlayingManager {
    private static let maximumArtworkBytes = 5 * 1024 * 1024

    private var artworkOperation: ArtworkDownloadOperation?
    private var requestGeneration = 0
    private var currentArtworkURL: URL?
    private var currentFallbackAsset: String?
    private var fallbackArtwork: MPMediaItemArtwork?
    private var cachedArtwork: MPMediaItemArtwork?
    private var cachedArtworkURL: URL?
    private var failedArtworkURL: URL?

    func update(
        title: String,
        artist: String?,
        album: String?,
        duration: Double,
        currentTime: Double,
        rate: Double,
        artworkUrl: String?,
        fallbackArtworkAsset: String?
    ) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.update(
                    title: title,
                    artist: artist,
                    album: album,
                    duration: duration,
                    currentTime: currentTime,
                    rate: rate,
                    artworkUrl: artworkUrl,
                    fallbackArtworkAsset: fallbackArtworkAsset
                )
            }
            return
        }

        let url = validArtworkURL(artworkUrl)
        if url != currentArtworkURL {
            requestGeneration += 1
            artworkOperation?.cancel()
            artworkOperation = nil
            currentArtworkURL = url
            cachedArtwork = nil
            cachedArtworkURL = nil
            failedArtworkURL = nil
        }

        if fallbackArtworkAsset != currentFallbackAsset {
            currentFallbackAsset = fallbackArtworkAsset
            fallbackArtwork = fallbackArtworkAsset.flatMap(loadFallbackArtwork)
        }

        var nowPlayingInfo: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
        ]

        if let artist, !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            nowPlayingInfo[MPMediaItemPropertyArtist] = artist
        }

        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            nowPlayingInfo[MPMediaItemPropertyAlbumTitle] = album
        }

        if let artwork = artworkForCurrentTrack {
            nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
        if let url, cachedArtworkURL != url, failedArtworkURL != url, artworkOperation == nil {
            loadArtwork(from: url)
        }
    }

    func invalidatePendingArtwork() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.invalidatePendingArtwork() }
            return
        }
        requestGeneration += 1
        artworkOperation?.cancel()
        artworkOperation = nil
        failedArtworkURL = nil
    }

    func clear() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.clear() }
            return
        }
        invalidatePendingArtwork()
        currentArtworkURL = nil
        currentFallbackAsset = nil
        fallbackArtwork = nil
        cachedArtwork = nil
        cachedArtworkURL = nil
        failedArtworkURL = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private var artworkForCurrentTrack: MPMediaItemArtwork? {
        if let currentArtworkURL, cachedArtworkURL == currentArtworkURL, let cachedArtwork {
            return cachedArtwork
        }
        return fallbackArtwork
    }

    private func loadArtwork(from url: URL) {
        let generation = requestGeneration
        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        let operation = ArtworkDownloadOperation(
            request: request,
            maximumBytes: Self.maximumArtworkBytes
        ) { [weak self] artworkData in
            guard let self else { return }
            let image = artworkData.flatMap(Self.downsampledImage(from:))

            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestGeneration == generation, self.currentArtworkURL == url else { return }
                self.artworkOperation = nil
                guard let image else {
                    self.failedArtworkURL = url
                    return
                }
                self.cachedArtwork = Self.mediaArtwork(from: image)
                self.cachedArtworkURL = url
                self.applyCachedArtwork()
            }
        }
        artworkOperation = operation
        operation.start()
    }

    private func loadFallbackArtwork(assetKey: String) -> MPMediaItemArtwork? {
        guard let path = Bundle.main.path(forResource: assetKey, ofType: nil),
              let image = UIImage(contentsOfFile: path) else { return nil }
        return Self.mediaArtwork(from: image)
    }

    private func applyCachedArtwork() {
        guard let artworkForCurrentTrack,
              var nowPlayingInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        nowPlayingInfo[MPMediaItemPropertyArtwork] = artworkForCurrentTrack
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    private static func downsampledImage(from data: Data) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: image)
    }

    private static func mediaArtwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
