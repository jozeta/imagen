import CoreGraphics
import Foundation

/// Click-to-select on Replace and Remove: a click asks SAM (through `selectRun`) for the outline under it, and the mask
/// becomes it (plain), adds it (Shift) or takes it away (Option). One click decodes at a time, counted like a job from
/// `onJobStart` to its return; a warm-up loads the model and encodes the image when Select is chosen. A result for an
/// image no longer open is dropped.
public extension StudioState {
    /// A best score under this shows the low-confidence message (the region is still added).
    nonisolated static let lowConfidenceScore: Float = 0.6

    var canSelect: Bool {
        mode == .edit && (editTask == .replace || editTask == .remove) && source != nil && selectRun != nil
            && isAvailable(.select) && !isRunning && !isImproving && !isOpening && !isSelecting
    }

    /// A warm-up is loading the model and encoding the image (a click meanwhile waits behind it).
    var isPreparingSelection: Bool { warmUpTask != nil }

    /// The canvas's accessibility value with the Select tool: the crosshair and what the mask holds.
    var selectCanvasValue: String {
        var parts = ["Select tool."]
        if let crosshair, let source {
            let across = Int((crosshair.x / CGFloat(max(source.width, 1)) * 100).rounded())
            let down = Int((crosshair.y / CGFloat(max(source.height, 1)) * 100).rounded())
            parts.append("Crosshair at \(across) % across, \(down) % down.")
        }
        if maskLayers.isEmpty {
            parts.append("Nothing selected yet.")
        } else if maskLayers.count == 1, case let .region(region, erases: false) = maskLayers[0] {
            parts.append("Selection covers about \(Int((region.coverage * 100).rounded())) % of the image.")
        } else {
            parts.append("The mask has \(maskLayers.count) parts.")
        }
        return parts.joined(separator: " ")
    }

    /// The last change is a click (or Next outline) whose region has other outlines that differ.
    var canNextOutline: Bool {
        guard !isSelecting, !isRunning, maskUndo.last?.change == .selection,
              case let .region(region, _)? = maskLayers.last else { return false }
        return region.hasOtherOutlines
    }

    /// The Select tool is chosen but its model isn't installed: the studio shows `.select`'s banner. Replace's or
    /// Remove's own banner wins when they are unavailable themselves.
    var showsSelectBanner: Bool {
        maskTool == .select && mode == .edit && (editTask == .replace || editTask == .remove)
            && !isAvailable(.select) && isAvailable(currentFeature)
    }

    /// Asks for the outline under `point` (image pixels); does nothing if `canSelect` is false. Option with nothing
    /// painted yet only says so.
    func select(at point: CGPoint, mode: SelectMode) {
        guard canSelect, let source, let run = selectRun else { return }
        selectMessage = nil
        selectAnnouncement = nil
        guard mode != .subtract || maskLayers.contains(where: \.paints) else {
            return report(Self.selectNothingToSubtract)
        }
        let id = UUID(), key = imageKey
        selectID = id
        isSelecting = true
        onJobStart?()
        selectTask = Task {
            let slow = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled, self.selectID == id { self.selectMessage = Self.selectPreparing }
            }
            let result: Result<RegionMask?, Error>
            do {
                result = .success(try await run(source, key, point))
            } catch {
                result = .failure(error)
            }
            slow.cancel()
            let coverage = await Task.detached { (try? result.get())??.coverage }.value
            self.finishSelect(result, coverage: coverage, id: id, key: key, mode: mode)
        }
    }

    /// Select subject: a click at the most salient object's centre (the image's centre when there is none).
    func selectSubject() {
        guard canSelect, let source else { return }
        let key = imageKey, find = subjectPoint
        Task {
            let point = await find(source)
            guard key == self.imageKey else { return }
            self.select(at: point, mode: .replace)
        }
    }

    /// Next outline: the last click's region with its next candidate (by score, cycling); undoable.
    func nextOutline() {
        guard canNextOutline, case let .region(region, erases)? = maskLayers.last else { return }
        let next = region.nextOutline()
        changeMask(.selection) { $0[$0.count - 1] = .region(next, erases: erases) }
        selectAnnouncement = Self.selectAnnouncement(coverage: next.coverage)
    }

    /// The arrow keys: the first press shows the crosshair at the image's centre, later ones move it 2 % of the image
    /// (10 % with `large`), held on the image.
    func moveCrosshair(across: Int, down: Int, large: Bool) {
        guard let source else { return }
        let width = CGFloat(source.width), height = CGFloat(source.height)
        guard let current = crosshair else {
            crosshair = CGPoint(x: width / 2, y: height / 2)
            return
        }
        let step: CGFloat = large ? 0.1 : 0.02
        crosshair = CGPoint(x: min(max(current.x + CGFloat(across) * step * width, 0), max(width - 1, 0)),
                            y: min(max(current.y + CGFloat(down) * step * height, 0), max(height - 1, 0)))
    }

    /// Return (Shift: add, Option: take away): a click at the crosshair, or at the centre before it shows.
    func selectAtCrosshair(mode: SelectMode) {
        guard let source else { return }
        select(at: crosshair ?? CGPoint(x: CGFloat(source.width) / 2, y: CGFloat(source.height) / 2), mode: mode)
    }

    /// Puts back the tool of an earlier launch, without reporting it.
    func restoreMaskTool(_ tool: MaskTool) {
        let report = onMaskToolChange
        onMaskToolChange = nil
        maskTool = tool
        onMaskToolChange = report
    }
}

extension StudioState {
    /// A new image is open: no click or warm-up for the earlier one counts, its undo stack and crosshair go, and the
    /// new image warms up when Select is chosen.
    func imageOpened() {
        selectTask?.cancel()
        selectTask = nil
        selectID = nil
        isSelecting = false
        cancelWarmUp()
        maskUndo = []
        crosshair = nil
        selectMessage = nil
        selectAnnouncement = nil
        imageKey = UUID()
        warmUpSelection()
    }

    /// With Select chosen on Replace or Remove, the model available and nothing running, loads the model and encodes the open image in the
    /// background, once per image. Its failures are silent: the click reports them.
    func warmUpSelection() {
        guard maskTool == .select, mode == .edit, editTask == .replace || editTask == .remove, let source,
              let run = selectRun, isAvailable(.select), !isRunning, !isImproving, warmedKey != imageKey else { return }
        let key = imageKey
        warmedKey = key
        onJobStart?()
        let id = UUID()
        warmUpID = id
        warmUpTask = Task {
            _ = try? await run(source, key, nil)
            // Only this warm-up's own handle: a cancelled one ending late leaves a newer one (same image) alone.
            if self.warmUpID == id {
                self.warmUpTask = nil
                self.warmUpID = nil
            }
        }
    }

    /// Stops a warm-up still running (a job starts, or another image opens); the image can warm up again later. Core ML
    /// doesn't stop at once, so the task is kept in `cancelledWarmUp` for the next job or Improve to await.
    func cancelWarmUp() {
        guard let warmUpTask else { return }
        warmUpTask.cancel()
        cancelledWarmUp = warmUpTask
        self.warmUpTask = nil
        warmUpID = nil
        warmedKey = nil
    }

    private func finishSelect(_ result: Result<RegionMask?, Error>, coverage: Double?, id: UUID, key: UUID,
                              mode: SelectMode) {
        guard id == selectID, key == imageKey else { return }
        selectID = nil
        selectTask = nil
        isSelecting = false
        selectMessage = nil
        switch result {
        case let .success(region?):
            apply(region, coverage: coverage ?? region.coverage, mode: mode)
        case .success(nil):
            report(Self.selectNothingFound)
        case .failure(JobError.modelMissing):
            // The app checks the models again; if the selection model still counts as installed, nothing greys out
            // to explain it, so the click says it failed.
            onSelectModelMissing?()
            if isAvailable(.select) { report(Self.selectFailed) }
        case .failure(JobError.cancelled), .failure(is CancellationError):
            break
        case let .failure(error as JobError) where error.isMemory:
            report(Self.message(for: error))
        case .failure:
            report(Self.selectFailed)
        }
    }

    /// The mask becomes the region, adds it or takes it away; a low score says so, else its coverage is announced.
    private func apply(_ region: RegionMask, coverage: Double, mode: SelectMode) {
        changeMask(.selection) { layers in
            switch mode {
            case .replace: layers = [.region(region, erases: false)]
            case .add: layers.append(.region(region, erases: false))
            case .subtract: layers.append(.region(region, erases: true))
            }
        }
        if region.bestScore < Self.lowConfidenceScore {
            report(Self.selectLowConfidence)
        } else {
            selectAnnouncement = Self.selectAnnouncement(coverage: coverage)
        }
    }

    private func report(_ message: String) {
        selectMessage = message
        selectAnnouncement = message
    }
}

private extension JobError {
    var isMemory: Bool {
        if case .memory = self { return true }
        return false
    }
}
