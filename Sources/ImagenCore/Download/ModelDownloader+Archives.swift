import Foundation

extension ModelDownloader {
    static let unpackArchive: ArchiveUnpack = { try Unpacker.unpack($0, file: $1, into: $2) }

    /// Unpacks a verified zip on a detached utility task (ditto and the hashing block); cancelling the caller cancels it
    /// between its steps. Anything wrong with what the zip holds is `.badArchive`.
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
        } catch {
            throw DownloadError.badArchive(file: file.path)
        }
    }
}
