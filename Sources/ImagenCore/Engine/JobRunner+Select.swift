import CoreGraphics
import Foundation

/// Click-to-select. A click is planned like a job (the segmenter among the installed models, the memory guard on its
/// sizeless peak, a hash of changed files) and then runs the segmenter; nothing is made or saved and there is no text,
/// so the content limits don't apply (the Replace/Remove job that uses the mask is checked as always). Every failure is
/// a `JobError`, mapped as Improve's are.
extension JobRunner {
    /// Loads the segmenter and encodes `image` ahead of the first click (a warm-up).
    public func prepareSelection(image: CGImage, key: UUID) async throws {
        try await mapped {
            let segmentImage = try await self.segmentImage(image, key: key)
            try await self.callSegmenter { try await self.segmenter.prepare(segmentImage) }
        }
    }

    /// The outline under `point` (image pixels, top-left origin); nil when SAM finds nothing there.
    public func select(image: CGImage, key: UUID, at point: CGPoint) async throws -> RegionMask? {
        try await mapped {
            let segmentImage = try await self.segmentImage(image, key: key)
            return try await self.callSegmenter {
                try await self.segmenter.segment(SegmentRequest(image: segmentImage, point: point))
            }
        }
    }

    private func segmentImage(_ image: CGImage, key: UUID) async throws -> SegmentImage {
        let plan = try await choosePlan(style: .defaultStyle, task: .select, kind: .select, events: { _ in })
        return SegmentImage(variant: plan.variant, modelDirectory: store.root, image: image, key: key)
    }

    private func callSegmenter<T>(_ call: () async throws -> T) async throws -> T {
        do {
            return try await call()
        } catch {
            if error is CancellationError || Task.isCancelled { throw JobError.cancelled }
            if (error as? EngineFailure)?.isModelMissing == true { throw JobError.modelMissing }
            throw JobError.engine(Self.message(error))
        }
    }

    private func mapped<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as JobError {
            throw error
        } catch is CancellationError {
            throw JobError.cancelled
        } catch SelectionError.notInstalled {
            throw JobError.modelMissing
        } catch let error as SelectionError {
            throw JobError.selection(error)
        } catch {
            throw JobError.engine(Self.message(error))
        }
    }
}
