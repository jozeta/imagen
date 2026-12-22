import CoreGraphics
import CryptoKit
import Foundation

/// Provenance (docs/superpowers/specs/2026-12-22-uncensored-edits-design.md): an opened image is proven imagen's own
/// when its stamp matches its pixels under this Mac's key; Uncensored images are stamped, and so is every edit of a
/// proven image, so the chain stays provable. No key store, an unreadable key or any mismatch proves nothing.
extension JobRunner {
    /// The request with `sourceIsProven` set from its stamp; never trusts a flag it came with.
    func proven(_ request: JobRequest) async throws -> JobRequest {
        var request = request
        request.sourceIsProven = false
        guard request.task != .create, let source = request.source, let stamp = request.sourceStamp,
              let key = provenanceKey() else { return request }
        request.sourceIsProven = try await Self.offActor { ProvenanceStamp.verify(source, stamp: stamp, key: key) }
        try Task.checkCancellation()
        return request
    }

    /// The finished image's stamp: for an Uncensored style or an edit of a proven image; nil otherwise or without a key.
    func provenanceStamp(_ image: CGImage, request: JobRequest) async throws -> String? {
        guard request.style.isAdult || request.sourceIsProven, let key = provenanceKey() else { return nil }
        return try await Self.offActor { ProvenanceStamp.sign(image, key: key) }
    }

    private func provenanceKey() -> SymmetricKey? {
        try? provenanceKeys?.key()
    }
}
