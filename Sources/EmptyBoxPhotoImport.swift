import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO

// Two separate slots keep a single photo static and make mouth animation opt-in.
enum EBPortraitPhotoSlot: String, Identifiable {
    case closed, open
    var id: String { rawValue }
}

struct EBPortraitPhotoPicker: UIViewControllerRepresentable {
    let selected: (PHPickerResult?) -> Void
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let selected: (PHPickerResult?) -> Void
        init(selected: @escaping (PHPickerResult?) -> Void) { self.selected = selected }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { selected(results.first) }
    }
    static func sourceFile(_ result: PHPickerResult) async throws -> URL {
        let provider = result.itemProvider
        guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
            throw AppError.message("所选项目不是可读取的图片，请选择照片或 PNG 立绘。")
        }
        return try await withCheckedThrowingContinuation { continuation in
            // File representations avoid first allocating the full-resolution photo in memory.
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("portrait-photo-" + UUID().uuidString, isDirectory: true)
                do {
                    guard let url else { throw error ?? AppError.message("无法读取相册图片，请检查 iCloud 下载状态后重试。") }
                    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw AppError.message("所选图片无法读取。") }
                    guard (values.fileSize ?? 0) <= EBPortraitPhotoImport.maxSourceBytes else { throw AppError.message("图片超过 40 MB，请选择较小的图片。") }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appendingPathComponent("source").appendingPathExtension(UTType(type)?.preferredFilenameExtension ?? "image")
                    // The provider's URL expires on return from this callback, so copy it now.
                    try FileManager.default.copyItem(at: url, to: file)
                    continuation.resume(returning: file)
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

enum EBPortraitPhotoImport {
    static let maxPixel = 2048
    static let maxSourceBytes = 40 * 1024 * 1024
    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EmptyBox/Art", isDirectory: true)
    }
    static func copy(_ source: URL, role: EBRole, slot: EBPortraitPhotoSlot, preserving previous: EBArt,
                     root: URL? = nil, bundledRoot: URL? = nil) throws -> EBArt {
        let parent = root ?? defaultRoot
        let fm = FileManager.default
        let id = role.rawValue + "-photo-" + UUID().uuidString
        let destination = parent.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        do {
            if slot == .open {
                let oldFolder: URL
                if let old = previous.importedFolder {
                    guard safeName(old) else { throw AppError.message("原立绘目录无效，请先选择主立绘。") }
                    oldFolder = parent.appendingPathComponent(old, isDirectory: true)
                } else {
                    oldFolder = (bundledRoot ?? Bundle.main.bundleURL.appendingPathComponent("EmptyBox", isDirectory: true))
                        .appendingPathComponent(role.rawValue, isDirectory: true)
                }
                guard safeName(previous.closed) else { throw AppError.message("原闭口立绘文件名无效，请先选择主立绘。") }
                try writePNG(oldFolder.appendingPathComponent(previous.closed), to: destination.appendingPathComponent("normal-closed.png"))
            }
            let file = slot == .closed ? "normal-closed.png" : "normal-open.png"
            try writePNG(source, to: destination.appendingPathComponent(file))
            var art = EBArt()
            art.importedFolder = id
            art.closed = "normal-closed.png"
            art.open = slot == .open ? "normal-open.png" : ""
            // Never combine a new photo with the previous figure's emotion/mouth assets.
            art.useEmotions = false
            return art
        } catch {
            // The original portrait directory and source photo have not been modified.
            try? fm.removeItem(at: destination)
            throw error
        }
    }
    static func discard(_ art: EBArt, role: EBRole) {
        let prefix = role.rawValue + "-photo-"
        guard let name = art.importedFolder, safeName(name), name.hasPrefix(prefix),
              UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { return }
        try? FileManager.default.removeItem(at: defaultRoot.appendingPathComponent(name, isDirectory: true))
    }
    private static func safeName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("\\") && name == URL(fileURLWithPath: name).lastPathComponent
    }
    private static func writePNG(_ input: URL, to output: URL) throws {
        let values = try input.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw AppError.message("立绘图片不是可读取的普通文件。") }
        guard (values.fileSize ?? 0) <= maxSourceBytes else { throw AppError.message("图片超过 40 MB，请选择较小的图片。") }
        guard let source = CGImageSourceCreateWithURL(input as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw AppError.message("这张图片无法作为立绘读取，请选择 PNG、JPEG 或 HEIC 图片。")
        }
        // ImageIO applies orientation and preserves alpha while omitting camera metadata.
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw AppError.message("立绘保存失败，请检查可用空间后重试。") }
    }
}
