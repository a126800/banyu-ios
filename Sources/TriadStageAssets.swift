import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct TriadBackground: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var filename: String
    var imported = false

    static let bundled: [TriadBackground] = [
        .init(id: "studio", title: "午后画室", filename: "studio.jpg"),
        .init(id: "campus", title: "校园中庭", filename: "campus.jpg"),
        .init(id: "sakura", title: "樱花小径", filename: "sakura.jpg"),
        .init(id: "sunset", title: "落日长街", filename: "sunset.jpg"),
        .init(id: "house", title: "夜色门前", filename: "house.jpg")
    ]
    var url: URL? {
        guard filename == URL(fileURLWithPath: filename).lastPathComponent else { return nil }
        return imported ? TriadBackgroundFiles.directory.appendingPathComponent(filename) : Bundle.main.url(forResource: filename, withExtension: nil, subdirectory: "TriadBackgrounds")
    }
}

enum TriadBackgroundFiles {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PocketCompanion/TriadBackgrounds", isDirectory: true)
    }
    /// Downsample and strip camera metadata away from the main actor. Original photos are untouched.
    static func importImage(_ input: URL) throws -> TriadBackground {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw AppError.message("这张图片无法读取，请选择 JPEG、PNG 或 HEIC 图片。") }
        let id = UUID().uuidString
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(id + ".jpg")
        let temporary = directory.appendingPathComponent(id + ".tmp")
        guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw AppError.message("背景图片无法保存。") }
        defer { try? FileManager.default.removeItem(at: temporary) }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw AppError.message("背景图片保存失败。") }
        try FileManager.default.moveItem(at: temporary, to: destination)
        return .init(id: id, title: "我的背景", filename: destination.lastPathComponent, imported: true)
    }
}

@MainActor final class TriadBackgroundLibrary: ObservableObject {
    @Published private(set) var selection: String
    @Published private(set) var personal: [TriadBackground]
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.string(forKey: "triad.stage.background") ?? "studio"
        personal = defaults.data(forKey: "triad.stage.backgrounds").flatMap { try? JSONDecoder().decode([TriadBackground].self, from: $0) } ?? []
    }
    var all: [TriadBackground] { TriadBackground.bundled + personal }
    var current: TriadBackground { all.first { $0.id == selection } ?? TriadBackground.bundled[0] }
    func select(_ value: TriadBackground) { selection = value.id; defaults.set(value.id, forKey: "triad.stage.background") }
    func add(_ value: TriadBackground) {
        personal.append(value)
        if let data = try? JSONEncoder().encode(personal) { defaults.set(data, forKey: "triad.stage.backgrounds") }
        select(value)
    }
}

/// Shared, bounded image cache. Decode is always scheduled off the main thread.
private enum TriadStageImages {
    static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>(); cache.totalCostLimit = 48 * 1024 * 1024; cache.countLimit = 32; return cache
    }()
    static func read(_ urls: [URL], pixels: Int) -> UIImage? {
        for url in urls {
            let key = (url.path + "#" + String(pixels)) as NSString
            if let image = cache.object(forKey: key) { return image }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixels,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { continue }
            let image = UIImage(cgImage: cg); cache.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height); return image
        }
        return nil
    }
    struct Pair { let closed: UIImage; let open: UIImage? }
    static func portraits(_ character: EBCharacter) -> [String: Pair] {
        let base = character.art.importedFolder.map { EBPortraitPhotoImport.defaultRoot.appendingPathComponent($0) }
            ?? Bundle.main.bundleURL.appendingPathComponent("EmptyBox/" + character.id.rawValue)
        func image(_ names: [String]) -> UIImage? {
            let urls = names.filter { !$0.isEmpty && $0 == URL(fileURLWithPath: $0).lastPathComponent }.map { base.appendingPathComponent($0) }
            return read(urls, pixels: 1100)
        }
        var pairs: [String: Pair] = [:]
        guard let normal = image([character.art.closed]) else { return pairs }
        let opened = character.art.open.isEmpty ? nil : image([character.art.open])
        pairs["normal"] = Pair(closed: normal, open: opened)
        if character.art.useEmotions {
            for emotion in ["happy", "angry", "sad", "shy"] {
                let closed = image([emotion + "-closed.png"]) ?? normal
                // A one-image portrait stays static even if a bundled emotion-open file exists.
                let open = character.art.open.isEmpty ? nil : image([emotion + "-open.png"]) ?? opened
                pairs[emotion] = Pair(closed: closed, open: open)
            }
        }
        return pairs
    }
}

struct TriadBackgroundImage: View {
    let background: TriadBackground
    var thumbnail = false
    @State private var bitmap: UIImage?
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(red: 0.25, green: 0.22, blue: 0.32)
                if let bitmap { Image(uiImage: bitmap).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped() }
            }
        }
        .task(id: background.id) {
            guard let url = background.url else { return }
            let pixels = thumbnail ? 400 : 1800
            let next = await Task.detached(priority: .userInitiated) { TriadStageImages.read([url], pixels: pixels) }.value
            guard !Task.isCancelled, let next else { return }; bitmap = next
        }
        .accessibilityIdentifier("triad-background-" + background.id)
    }
}

/// Retain both mouth images in a single view identity; speech never rebuilds or blanks the figure.
@MainActor struct TriadStagePortrait: View {
    let character: EBCharacter
    @ObservedObject var lips: LipLevel
    let speaking: Bool
    let playing: Bool
    let emotion: String
    @State private var pairs: [String: TriadStageImages.Pair] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let lavender = Color(red: 0.78, green: 0.67, blue: 0.94)
    private var artKey: String { character.id.rawValue + "|" + (character.art.importedFolder ?? "bundle") + "|" + character.art.closed + "|" + character.art.open + "|" + String(character.art.useEmotions) }
    var body: some View {
        let pair = pairs[emotion] ?? pairs["normal"]
        let opened = speaking && playing && lips.opening > 0.16 && pair?.open != nil
        ZStack(alignment: .bottom) {
            if let pair {
                Image(uiImage: pair.closed).resizable().scaledToFit().opacity(opened ? 0 : 1)
                if let open = pair.open { Image(uiImage: open).resizable().scaledToFit().opacity(opened ? 1 : 0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .compositingGroup()
        .shadow(color: speaking ? lavender.opacity(0.65) : .clear, radius: speaking ? 9 : 0, x: 0, y: 0)
        .offset(y: speaking && !reduceMotion ? -3 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: speaking)
        .task(id: artKey) {
            let value = character
            let decoded = await Task.detached(priority: .userInitiated) { TriadStageImages.portraits(value) }.value
            if !Task.isCancelled { pairs = decoded }
        }
        .accessibilityLabel(character.displayName + (speaking ? "，正在发言" : ""))
        .accessibilityIdentifier("triad-portrait-" + character.id.rawValue)
    }
}
