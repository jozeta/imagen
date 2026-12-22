import CoreGraphics
import CryptoKit
import Foundation

/// Provenance (docs/superpowers/specs/2026-12-22-uncensored-edits-design.md): an opened image is proven imagen's own
/// when its stamp matches its pixels under this Mac's key; Uncensored images are stamped, and so is every edit of a
/// proven image, so the chain stays provable. No key store, an unreadable key or any mismatch proves nothing.
extension JobRunner {
    /// The request with `sourceIsProven` set from its stamp and the key read for the save; never trusts a flag it came
    /// with. The Keychain is read only for work that may be stamped (an Uncensored style, or a stamp to check).
    func proven(_ request: JobRequest) async throws -> JobRequest {
        var request = request
        request.sourceIsProven = false
        request.provenanceKey = nil
        let stamp = request.task == .create ? nil : request.sourceStamp
        guard request.style.isAdult || stamp.map(ProvenanceStamp.isWellFormed) == true,
              let key = try? provenanceKeys?.key() else { return request }
        request.provenanceKey = key
        guard let source = request.source, let stamp else { return request }
        request.sourceIsProven = try await Self.offActor { ProvenanceStamp.verify(source, stamp: stamp, key: key) }
        try Task.checkCancellation()
        return request
    }

    /// The finished image's stamp: for an Uncensored image made from text alone, or an edit of a proven image (never
    /// anything else, whatever its style); nil otherwise or without a key.
    func provenanceStamp(_ image: CGImage, request: JobRequest) async throws -> String? {
        let fromText = request.style.isAdult && request.task == .create && request.usedReferences.isEmpty
        guard fromText || request.sourceIsProven, let key = request.provenanceKey else { return nil }
        return try await Self.offActor { ProvenanceStamp.sign(image, key: key) }
    }
}
