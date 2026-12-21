import Foundation
import XCTest
@testable import ImagenCore

/// Writes small zips for the archive tests, built at run time: stored (uncompressed) entries with chosen names, Unix
/// modes and declared sizes, so a test can craft what a real tool wouldn't write. `ditto(_:to:)` makes a real one.
enum ZipFixture {
    struct Entry {
        var name: String
        var data = Data()
        /// The Unix mode in the central directory (type and permissions); nil writes an entry from a non-Unix host.
        var mode: UInt16? = 0o100644
        /// The uncompressed size the directory claims, when it should differ from `data`'s.
        var declaredSize: UInt32?
        var flags: UInt16 = 0
        /// The name in the local header, when it should differ from the directory's.
        var localName: String?
        /// Extra fields for the central directory entry.
        var extra = Data()

        static func file(_ name: String, _ data: Data, mode: UInt16 = 0o100644) -> Entry {
            Entry(name: name, data: data, mode: mode)
        }

        static func folder(_ name: String) -> Entry {
            Entry(name: name.hasSuffix("/") ? name : name + "/", mode: 0o040755)
        }
    }

    enum Ending {
        /// A plain end-of-central-directory record.
        case plain
        /// A zip64 end record and locator before the plain one, whose counts say 0xFFFF.
        case zip64
        /// The plain record claims the directory lies past the end of the file.
        case directoryOutside
        /// The plain record says the archive spans two disks.
        case multiDisk
    }

    static func write(_ entries: [Entry], to url: URL, ending: Ending = .plain, comment: Data = Data()) throws {
        var out = Data()
        var central = Data()
        for entry in entries {
            let offset = UInt32(out.count)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let localName = Data((entry.localName ?? entry.name).utf8)
            out.append(le32(0x0403_4b50))
            out.append(le16(20)); out.append(le16(entry.flags)); out.append(le16(0))     // version, flags, stored
            out.append(le16(0)); out.append(le16(0x21))                                      // time, date
            out.append(le32(crc)); out.append(le32(size)); out.append(le32(size))
            out.append(le16(UInt16(localName.count))); out.append(le16(0))
            out.append(localName)
            out.append(entry.data)

            let name = Data(entry.name.utf8)
            central.append(le32(0x0201_4b50))
            central.append(le16(entry.mode == nil ? 20 : 0x0314))                           // made by: Unix 2.0 / DOS
            central.append(le16(20)); central.append(le16(entry.flags)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0x21))
            central.append(le32(crc)); central.append(le32(size)); central.append(le32(entry.declaredSize ?? size))
            central.append(le16(UInt16(name.count))); central.append(le16(UInt16(entry.extra.count)))
            central.append(le16(0)); central.append(le16(0)); central.append(le16(0))      // comment, disk, internal
            central.append(le32(UInt32(entry.mode ?? 0) << 16))
            central.append(le32(offset))
            central.append(name)
            central.append(entry.extra)
        }
        let directoryOffset = UInt32(out.count)
        out.append(central)
        var count = UInt16(entries.count)
        if ending == .zip64 {
            let zip64End = UInt64(out.count)
            out.append(le32(0x0606_4b50)); out.append(le64(44)); out.append(le16(45)); out.append(le16(45))
            out.append(le32(0)); out.append(le32(0))
            out.append(le64(UInt64(entries.count))); out.append(le64(UInt64(entries.count)))
            out.append(le64(UInt64(central.count))); out.append(le64(UInt64(directoryOffset)))
            out.append(le32(0x0706_4b50)); out.append(le32(0)); out.append(le64(zip64End)); out.append(le32(1))
            count = 0xFFFF
        }
        out.append(le32(0x0605_4b50))
        out.append(le16(ending == .multiDisk ? 1 : 0)); out.append(le16(0))
        out.append(le16(count)); out.append(le16(count))
        out.append(le32(UInt32(central.count)))
        out.append(le32(ending == .directoryOutside ? directoryOffset + 1_000_000 : directoryOffset))
        out.append(le16(UInt16(comment.count)))
        out.append(comment)
        try out.write(to: url)
    }

    /// A real zip of `folder` (its name as the top folder) made by `/usr/bin/ditto -c -k --keepParent`.
    static func ditto(_ folder: URL, to zip: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", "--keepParent", folder.path,
                             zip.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// A fake `.mlpackage` folder in `parent`, laid out like the upscaler's: the folder, its files as catalog entries
    /// (paths relative to `parent`) and their bytes by path.
    static func package(in parent: URL, top: String = "m.mlpackage") throws -> Package {
        let contents = [
            "\(top)/Manifest.json": Data("{\"manifest\": 1}".utf8),
            "\(top)/Data/com.apple.CoreML/model.mlmodel": DownloadFixtures.bytes(300, seed: 3),
            "\(top)/Data/com.apple.CoreML/weights/weight.bin": DownloadFixtures.bytes(2000, seed: 9),
        ]
        let files = contents.keys.sorted().map { DownloadFixtures.file($0, content: contents[$0]!) }
        for (path, data) in contents {
            let url = parent.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return Package(folder: parent.appendingPathComponent(top, isDirectory: true), files: files, contents: contents)
    }

    struct Package {
        let folder: URL
        let files: [ModelFile]
        let contents: [String: Data]
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }

    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    private static func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func le64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
}

/// A component holding one model zip, as the upscaler's catalog entry lays it out, built from a fake package.
struct ArchiveFixture {
    let component: ModelComponent
    /// The zip's bytes, and the package's files by path.
    let zip: Data
    let contents: [String: Data]
    let top: String

    var archive: ModelFile { component.files[0] }
    var inner: [ModelFile] { component.files[0].unpack ?? [] }

    /// `scratch` holds the package and zip while they are made (a folder of its own, outside any models root).
    static func make(in scratch: URL, id: String = "upscaler", top: String = "m.mlpackage") throws -> ArchiveFixture {
        let package = try ZipFixture.package(in: scratch.appendingPathComponent("src-\(UUID().uuidString)"), top: top)
        let zipURL = scratch.appendingPathComponent("\(UUID().uuidString).zip")
        try ZipFixture.ditto(package.folder, to: zipURL)
        let zip = try Data(contentsOf: zipURL)
        var file = DownloadFixtures.file("\(top).zip", content: zip)
        file.unpack = package.files
        let component = ModelComponent(id: id, role: .upscaler, repo: "org/upscaler", revision: DownloadFixtures.rev40,
                                       installPath: "upscalers/\(id)", files: [file])
        return ArchiveFixture(component: component, zip: zip, contents: package.contents, top: top)
    }

    /// The upscaler's variant over this component.
    func variant(_ id: String = "up") -> ModelVariant {
        ModelVariant(id: id, displayName: id, quantization: .fp16, licence: "BSD-3-Clause",
                     licenceURL: URL(string: "https://example.com/LICENSE")!, componentIDs: [component.id],
                     peaks: [PeakMemory(kind: .upscale, side: 0, bytes: 1000)], defaultSteps: 1, tasks: [.upscale],
                     engine: .coreMLUpscaler)
    }

    /// Writes the zip and the unpacked files into `store` as an install leaves them, and a verified marker unless
    /// `marker` is false.
    func install(in store: ModelStore, marker: Bool = true) throws {
        let folder = store.directory(for: component)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try zip.write(to: store.fileURL(archive, of: component))
        for file in inner {
            let url = store.fileURL(file, of: component)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents[file.path]!.write(to: url)
        }
        if marker { try store.writeVerifiedMarker(for: component) }
    }
}
