import Foundation

extension ModelDownloader {
    static let unpackArchive: ArchiveUnpack = { try Unpacker.unpack($0, file: $1, into: $2) }

    /// Unpacks a verified zip on a detached utility task (extraction and hashing block); cancelling the caller cancels it
    /// between its steps. A full disk is `.notEnoughDisk`; anything else, mostly what the zip holds, is `.badArchive`.
    func unpackOffActor(_ file: ModelFile, of component: ModelComponent) async throws {
        let archive = store.fileURL(file, of: component), folder = store.directory(for: component)
        let unpack = unpack
        let work = Task.detached(priority: .utility) { try unpack(archive, file, folder) }
        do {
            try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch let error as DownloadError {
            throw error
        } catch is CancellationError {
            throw DownloadError.cancelled
        } catch where Self.isOutOfSpace(error) {
            let needed = (file.unpack ?? []).reduce(0) { $0 + $1.size }
            throw DownloadError.notEnoughDisk(needed: needed, available: diskSpace(folder))
        } catch {
            throw DownloadError.badArchive(file: file.path)
        }
    }
}
