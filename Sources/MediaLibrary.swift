import Foundation
import UIKit
import ImageIO
import AVFoundation

/// Lookup facade used by chat code. Image stickers live in `StickerStore`; the old emoji ids stay
/// resolvable so earlier conversations still render.
enum StickerLibrary {
    struct Item: Identifiable, Hashable, Codable {
        let id: String
        var title: String
        var symbol: String
        var file: String? = nil
        var builtin = false
    }

    static let legacy: [Item] = [
        Item(id: "happy", title: "开心", symbol: "😊"),
        Item(id: "shy", title: "害羞", symbol: "☺️"),
        Item(id: "pout", title: "哼", symbol: "😤"),
        Item(id: "confused", title: "疑惑", symbol: "🤔"),
        Item(id: "sleepy", title: "困困", symbol: "🥱"),
        Item(id: "hug", title: "抱抱", symbol: "🫂"),
        Item(id: "fish", title: "大肥鱼", symbol: "🐟")
    ]

    /// Stickers she can send and you can pick.
    @MainActor static var items: [Item] { StickerStore.shared.items }

    /// Resolves an id written by the model: exact id, "id=title", or just the title.
    @MainActor static func item(_ raw: String?) -> Item? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let candidates = [raw, raw.components(separatedBy: "=").first ?? raw, raw.components(separatedBy: "=").last ?? raw]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let all = StickerStore.shared.items
        for key in candidates {
            if let found = all.first(where: { $0.id == key }) ?? legacy.first(where: { $0.id == key }) { return found }
        }
        for key in candidates {
            if let found = all.first(where: { $0.title == key }) { return found }
        }
        return nil
    }
}

enum MediaLibrary {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("PocketCompanion/Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func saveImage(_ data: Data) throws -> MessageImage {
        guard data.count <= 25_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else {
            throw AppError.message("图片无法读取或超过 25 MB。")
        }
        let name = UUID().uuidString + ".jpg"
        let bitmap = UIImage(cgImage: image)
        let qualities: [CGFloat] = [0.82, 0.62, 0.45]
        guard let compressed = qualities.lazy.compactMap({ bitmap.jpegData(compressionQuality: $0) })
            .first(where: { $0.count <= 1_000_000 }) else {
            throw AppError.message("图片压缩后仍超过 1 MB，请选择更小的图片。")
        }
        try compressed.write(to: root.appendingPathComponent(name), options: .atomic)
        return MessageImage(path: name, width: image.width, height: image.height, altText: nil)
    }

    static func file(_ path: String) -> URL? {
        let filename = (path as NSString).lastPathComponent
        guard let ext = filename.split(separator: ".").last, ["jpg", "wav"].contains(String(ext)),
              UUID(uuidString: (filename as NSString).deletingPathExtension) != nil else { return nil }
        return root.appendingPathComponent(filename)
    }

    static func data(for image: MessageImage) -> Data? {
        file(image.path).flatMap { try? Data(contentsOf: $0) }
    }

    static func remove(_ image: MessageImage) { if let url = file(image.path) { try? FileManager.default.removeItem(at: url) } }

    static func saveAudio(_ bytes: Data) throws -> (file: String, duration: Double) {
        let player = try AVAudioPlayer(data: bytes)
        let name = UUID().uuidString + ".wav"
        try bytes.write(to: root.appendingPathComponent(name), options: .atomic)
        return (name, player.duration)
    }
}
