import AppKit
import CryptoKit
import ImageIO
import SwiftUI

struct Favicon: View {
    let url: URL?
    let host: String
    var size: CGFloat = 12

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? url.flatMap(FaviconCache.shared.cached) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                MonogramIcon(host: host)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size / 4, style: .continuous))
        .task(id: url) {
            guard let url else { return }
            image = await FaviconCache.shared.image(for: url)
        }
    }
}

/// Favicons decoded once and shared by every row that shows them.
///
/// AsyncImage keeps nothing: each palette row, Deck card and trail chip that appears
/// fetched and decoded its icon again. Here each URL is fetched once (concurrent
/// requests share the same task), kept in memory and on disk (so icons are there
/// at once after a relaunch), and a missing icon isn't asked for again for a while.
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()

    private let images = NSCache<NSURL, NSImage>()
    /// When each icon last failed to load.
    private var missing: [URL: Date] = [:]
    private var loading: [URL: Task<NSImage?, Never>] = [:]
    private let folder: URL
    private static let retryAfter: TimeInterval = 10 * 60

    private init() {
        images.countLimit = 500
        images.totalCostLimit = 8 << 20
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Favicons", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Memory is tight: forget decoded icons (they're still on disk).
    func purge() {
        images.removeAllObjects()
    }

    func cached(_ url: URL) -> NSImage? {
        images.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> NSImage? {
        if let image = cached(url) { return image }
        if let failed = missing[url], Date.now.timeIntervalSince(failed) < Self.retryAfter { return nil }
        if let task = loading[url] { return await task.value }
        let file = folder.appending(path: Self.fileName(for: url))
        let task = Task<NSImage?, Never> {
            // Decode and downsample off the main thread so huge 512px PNG/ICO favicons
            // never block UI rendering or bloat memory.
            if let cg = await Task.detached(priority: .userInitiated, operation: { Self.decodeFile(file) }).value {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
            else { return nil }
            let cg = await Task.detached(priority: .userInitiated) {
                let decoded = Self.decodeData(data)
                if decoded != nil { try? data.write(to: file, options: .atomic) }
                return decoded
            }.value
            if let cg { return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)) }
            // Fallback for formats ImageIO doesn't decode (rare).
            guard let fallback = NSImage(data: data) else { return nil }
            Task.detached(priority: .utility) { try? data.write(to: file, options: .atomic) }
            return fallback
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            let cost = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh * 4 } ?? (64 * 64 * 4)
            images.setObject(image, forKey: url as NSURL, cost: cost)
            missing[url] = nil
        } else {
            missing[url] = .now
        }
        return image
    }

    private nonisolated static let maxIconPixels = 64

    private nonisolated static func decodeFile(_ file: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return decodeData(data)
    }

    private nonisolated static func decodeData(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxIconPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A stable, filesystem-safe name for an icon URL.
    private static func fileName(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// Stable coloured square with the site's first letter, used until a favicon loads.
struct MonogramIcon: View {
    let host: String

    var body: some View {
        let letter = host.first.map { String($0).uppercased() } ?? "•"
        Rectangle()
            .fill(color)
            .overlay {
                Text(letter)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
    }

    private var color: Color { Self.color(for: host) }

    static func color(for host: String) -> Color {
        let hue = Double(host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 360) / 360
        return Color(hue: hue, saturation: 0.55, brightness: 0.72)
    }
}
