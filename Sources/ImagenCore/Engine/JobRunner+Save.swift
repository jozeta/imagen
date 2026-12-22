import CoreGraphics
import Foundation

extension JobRunner {
    /// Saves the PNG and adds it to the history. Upscale's PNG has no prompt, style or seed (it has none), but its
    /// factor.
    func save(_ image: CGImage, request: JobRequest, references: [CGImage], variant: ModelVariant,
              seed: UInt64) async throws -> JobResult {
        let date = Date()
        var metadata = ["task": request.task.rawValue, "variant": variant.id, "size": "\(image.width)x\(image.height)"]
        let factor = request.task == .upscale ? request.upscaleFactor : nil
        if let factor {
            metadata["factor"] = String(factor.rawValue)
        } else {
            metadata["prompt"] = request.prompt
            metadata["style"] = request.style.recordedName
            metadata["seed"] = String(seed)
        }
        if !references.isEmpty { metadata["references"] = String(references.count) }
        if let stamp = try await provenanceStamp(image, request: request) {
            metadata[ProvenanceStamp.metadataKey] = stamp
        } else if request.style.isAdult || request.claimsProvenance {
            metadata[ProvenanceStamp.claimKey] = "1"
        }
        if request.task == .extend, let layout = request.layout { metadata["layout"] = layout.rawValue }
        let url: URL
        do {
            url = try ImageExporter.savePNG(image, to: outputFolder, date: date, metadata: metadata)
        } catch {
            throw JobError.save(error.localizedDescription)
        }
        do {
            var item = HistoryItem(file: url, date: date, task: request.task, style: request.style,
                                   prompt: request.prompt, variantID: variant.id, seed: seed,
                                   width: image.width, height: image.height, originalPrompt: request.originalPrompt,
                                   layout: request.task == .extend ? request.layout : nil, upscaleFactor: factor)
            item.referencesStamped = request.referencesClaimStamp && !references.isEmpty
            item.provenanceClaimed = request.style.isAdult || request.claimsProvenance
            try await history.add(item, references: references)
        } catch HistoryError.readOnly(let file) {
            // The image is the user's work and is kept; only the history misses it.
            return JobResult(file: url, historyProblem: .readOnly(file))
        } catch {
            return JobResult(file: url, historyProblem: .notAdded)
        }
        return JobResult(file: url)
    }
}
