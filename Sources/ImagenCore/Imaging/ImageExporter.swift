import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageExportError: Error, Equatable {
    case cannotEncode
}

public enum ImageExporter {
    /// `imagen-2026-12-21-14.05.30.png`: 24-hour clock, in the calendar's time zone, independent of the user's locale.
    /// The year is always Gregorian: a Buddhist or Japanese calendar passed in only lends its time zone.
    public static func fileName(date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = gregorian
        formatter.timeZone = gregorian.timeZone
        formatter.dateFormat = "yyyy-MM-dd-HH.mm.ss"
        return "imagen-\(formatter.string(from: date)).png"
    }

    /// Writes the image as PNG into `folder` (created if missing) and returns the file's URL.
    /// An existing file is never overwritten: `-2`, `-3`, … is appended to the name.
    /// ImageIO only round-trips some standard PNG text keys (Description, Title, Author, Software, Copyright),
    /// so free-form keys are dropped. Metadata is stored as:
    /// `prompt` in `kCGImagePropertyPNGDescription`; every other pair as `key=value` lines (sorted by key) in
    /// `kCGImagePropertyPNGTitle`. Both are read back via `kCGImagePropertyPNGDictionary`.
    /// In those lines a key or value is escaped so one pair is always one line with one unescaped `=`: `\` becomes `\\`,
    /// `=` becomes `\=`, a line feed `\n` and a carriage return `\r` (backslash and letter).
    public static func savePNG(_ image: CGImage, to folder: URL, date: Date, metadata: [String: String],
                               calendar: Calendar = .current) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let temp = folder.appendingPathComponent(".imagen-\(UUID().uuidString).tmp")
        do {
            try encode(image, metadata: metadata, to: temp)
            let target = try move(temp, into: folder, name: fileName(date: date, calendar: calendar))
            return target
        } catch {
            try? fileManager.removeItem(at: temp)
            throw error
        }
    }

    /// Writes the image as PNG without metadata at exactly `url`, replacing a file there (written to a temporary file
    /// next to it first, so a failed write leaves no partial file).
    public static func writePNG(_ image: CGImage, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".imagen-\(UUID().uuidString).tmp")
        do {
            try encode(image, metadata: [:], to: temp)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    private static func encode(_ image: CGImage, metadata: [String: String], to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageExportError.cannotEncode
        }
        var text: [CFString: Any] = [:]
        if let prompt = metadata["prompt"] { text[kCGImagePropertyPNGDescription] = prompt }
        let others = metadata.filter { $0.key != "prompt" }.sorted { $0.key < $1.key }
        if !others.isEmpty {
            text[kCGImagePropertyPNGTitle] = others.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "\n")
        }
        let properties: [CFString: Any] = [kCGImagePropertyPNGDictionary: text]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageExportError.cannotEncode }
    }

    private static func escape(_ text: String) -> String {
        var result = ""
        for character in text.unicodeScalars {
            switch character {
            case "\\": result += "\\\\"
            case "=": result += "\\="
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            default: result.unicodeScalars.append(character)
            }
        }
        return result
    }

    /// `moveItem` fails if the target exists, so a race between two saves cannot overwrite either file.
    private static func move(_ temp: URL, into folder: URL, name: String) throws -> URL {
        let base = (name as NSString).deletingPathExtension
        var counter = 1
        while true {
            let candidate = counter == 1 ? name : "\(base)-\(counter).png"
            let target = folder.appendingPathComponent(candidate)
            do {
                try FileManager.default.moveItem(at: temp, to: target)
                return target
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                counter += 1
            }
        }
    }
}
