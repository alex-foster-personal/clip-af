import AppKit
import ApplicationServices
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Putting a row on the clipboard, and pressing Cmd+V in the app underneath.
enum Paste {
    /// Writes the payload the way the rest of the system expects: text as text; an image
    /// as the picture plus its file and path; a file as the file plus its path.
    /// The recorder sees this like any other copy, so what you paste moves to the top.
    static func copy(_ payload: Payload, to pb: NSPasteboard = .general) {
        let item = NSPasteboardItem()
        switch payload {
        case .text(let text):
            item.setString(text, forType: .string)
        case .image(let url):
            // Under the file's own type (a JPEG is not PNG data), plus TIFF for apps that read only that.
            if Images.fitsInline(url), let data = try? Data(contentsOf: url) {
                let type = UTType(filenameExtension: url.pathExtension) ?? .png
                item.setData(data, forType: NSPasteboard.PasteboardType(type.identifier))
                if type != .png, type != .tiff, let tiff = NSImage(data: data)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
            }
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(url.path, forType: .string)
        case .file(let url):
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(url.path, forType: .string)
        case .files:
            copy([payload], delimiter: "\n", to: pb)
            return
        }
        pb.clearContents()
        pb.writeObjects([item])
    }

    /// Several rows at once: every file and image goes on as its own file, and the texts (or
    /// paths) as one string joined by the delimiter.
    static func copy(_ payloads: [Payload], delimiter: String, to pb: NSPasteboard = .general) {
        if payloads.count == 1, case .files = payloads[0] {} else if payloads.count == 1 { copy(payloads[0], to: pb); return }
        let combined = Rules.combined(payloads, delimiter: delimiter)
        pb.clearContents()
        if combined.files.isEmpty {
            pb.setString(combined.text, forType: .string)
        } else {
            let items: [NSPasteboardItem] = combined.files.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            }
            items[0].setString(combined.text, forType: .string)
            pb.writeObjects(items)
        }
    }

    static var canPressKeys: Bool { AXIsProcessTrusted() }

    /// Registers this app in the Accessibility list and shows the system prompt once.
    static func askForKeys() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Cmd+V into whatever app is frontmost. The panel never activates this app, so that is
    /// still the app the user was typing in.
    static func pressPaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }
}

/// "Copy selection": what is selected in the app in front, for when its own copy will not work.
/// Accessibility first (it reads the selection without touching the clipboard or the keyboard);
/// apps that draw their own text, terminals mostly, publish no selection there, so then a Cmd+C
/// is sent to that app and the clipboard watched for the result.
enum Selection {
    static func accessibilityText(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    static func pressCopy() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: down)   // C
            event?.flags = .maskCommand
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }
}

/// Image sizes that stay cheap however big the screenshot is. The preview decodes a
/// downsampled copy instead of the whole picture, and a very large file goes on the clipboard
/// as its file and path only, never as bytes held in memory.
enum Images {
    static let previewMaxPixels = 1600
    static let inlineMaxBytes = 32 << 20

    static func thumbnail(_ url: URL, maxPixels: Int = previewMaxPixels) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Any other file (PDF, video, document): Quick Look's own thumbnail, small, on demand.
    static func quickLook(_ url: URL, side: CGFloat = 640) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }

    static func fitsInline(_ url: URL, limit: Int = inlineMaxBytes) -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
        return size <= limit
    }
}
