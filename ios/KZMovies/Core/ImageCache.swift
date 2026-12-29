import ImageIO
import SwiftUI
import UIKit

/// Memory-conscious image cache tuned for iPhone 7 (A10 Fusion / 2GB RAM).
/// - Memory cache capped at 24 MB / 68 images
/// - Disk URLCache capped at 40 MB
/// - ImageIO thumbnail downsampling decodes bitmaps at display pixel size instead of full resolution
/// - Automatically purges memory cache on UIApplication.didReceiveMemoryWarningNotification
final class CinemaImageCache {
    static let shared = CinemaImageCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let urlSession: URLSession
    private let decodeQueue = DispatchQueue(label: "com.kamikaze.kzmovies.imagedecode", qos: .userInitiated, attributes: .concurrent)
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryCache.countLimit = 68
        memoryCache.totalCostLimit = 24 * 1024 * 1024 // 24 MB strict RAM cap for 2GB device

        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(
            memoryCapacity: 6 * 1024 * 1024,
            diskCapacity: 40 * 1024 * 1024,
            diskPath: "kz_movies_images"
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpMaximumConnectionsPerHost = 6
        config.httpAdditionalHeaders = [
            "User-Agent": EndpointVault.userAgent
        ]
        self.urlSession = URLSession(configuration: config)

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.memoryCache.removeAllObjects()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func clearMemory() {
        memoryCache.removeAllObjects()
    }

    func clearAll() {
        memoryCache.removeAllObjects()
        urlSession.configuration.urlCache?.removeAllCachedResponses()
    }

    private func cacheKey(for urlString: String, maxPixelSize: CGFloat) -> NSString {
        let bucket = Int((maxPixelSize / 100.0).rounded(.up) * 100.0)
        return "\(bucket)|\(urlString)" as NSString
    }

    func cachedImage(for urlString: String, maxPixelSize: CGFloat) -> UIImage? {
        memoryCache.object(forKey: cacheKey(for: urlString, maxPixelSize: maxPixelSize))
    }

    func loadImage(urlString: String, maxPixelSize: CGFloat) async -> UIImage? {
        guard let safeString = EndpointVault.sanitizeHttpsUrl(urlString),
              let url = URL(string: safeString) else {
            return nil
        }

        let key = cacheKey(for: safeString, maxPixelSize: maxPixelSize)
        if let hit = memoryCache.object(forKey: key) {
            return hit
        }

        var request = URLRequest(url: url)
        request.cachePolicy = .returnCacheDataElseLoad

        do {
            let (data, response) = try await urlSession.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard !Task.isCancelled else { return nil }

            let decoded: UIImage? = await withCheckedContinuation { continuation in
                decodeQueue.async {
                    let img = Self.downsample(data: data, maxPixelSize: maxPixelSize)
                    continuation.resume(returning: img)
                }
            }

            if let image = decoded {
                let cost = Self.estimatedByteCost(of: image)
                memoryCache.setObject(image, forKey: key, cost: cost)
            }
            return decoded
        } catch {
            return nil
        }
    }

    private static func downsample(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return UIImage(data: data)
        }
        let targetMax = max(120, min(maxPixelSize, 960))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }

    private static func estimatedByteCost(of image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 64 * 1024 }
        return max(1, cg.bytesPerRow * cg.height)
    }
}

/// Lightweight cached async image view for iOS 15+ with automatic cancellation and pixel downsampling.
struct CachedCinemaImage: View {
    let urlString: String
    var maxPixelSize: CGFloat = 360
    var contentMode: ContentMode = .fill
    var placeholderIcon: String = "film"

    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        ZStack {
            CinemaPalette.elevated
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if didFail {
                Image(systemName: placeholderIcon)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundColor(CinemaPalette.mutedSlate.opacity(0.6))
            }
        }
        .clipped()
        .onAppear {
            if let hit = CinemaImageCache.shared.cachedImage(for: urlString, maxPixelSize: maxPixelSize) {
                image = hit
            }
        }
        .task(id: "\(urlString)|\(Int(maxPixelSize))") {
            didFail = false
            guard !urlString.isEmpty else {
                image = nil
                didFail = true
                return
            }
            if let hit = CinemaImageCache.shared.cachedImage(for: urlString, maxPixelSize: maxPixelSize) {
                image = hit
                return
            }
            let loaded = await CinemaImageCache.shared.loadImage(urlString: urlString, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                if let loaded = loaded {
                    withAnimation(.easeOut(duration: 0.22)) {
                        image = loaded
                    }
                } else {
                    didFail = true
                }
            }
        }
    }
}
