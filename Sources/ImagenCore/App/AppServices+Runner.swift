import Foundation

extension AppServices {
    /// A job on the current runner, counted from the task's creation (`onJobStart`) to this return: a cancelled job's
    /// task can still be checking or loading.
    static func run(through slot: RunnerSlot) -> StudioState.Run {
        { request, events in
            guard let runner = await slot.runner else {
                await slot.end()
                throw JobError.engine("No runner")
            }
            do {
                let result = try await runner.run(request, events: events)
                await slot.end()
                return result
            } catch {
                await slot.end()
                throw error
            }
        }
    }

    /// ✨ Improve prompt on the current runner, counted like a job (`onJobStart` to its return): the encoder loads
    /// from the models folder.
    static func improve(through slot: RunnerSlot) -> StudioState.Improve {
        { prompt, style, references, onText in
            guard let runner = await slot.runner else {
                await slot.end()
                throw JobError.engine("No runner")
            }
            do {
                let improved = try await runner.improve(prompt: prompt, style: style, references: references,
                                                        onText: onText)
                await slot.end()
                return improved
            } catch {
                await slot.end()
                throw error
            }
        }
    }
}

extension AppServices {
    /// A click (or, with no point, a warm-up) on the current runner, counted like a job (`onJobStart` to its return):
    /// it reads, hashes and compiles the segmenter's files in the models folder, so a removal or a folder change waits.
    static func select(through slot: RunnerSlot) -> StudioState.Select {
        { image, key, point in
            guard let runner = await slot.runner else {
                await slot.end()
                throw JobError.engine("No runner")
            }
            do {
                let region: RegionMask?
                if let point {
                    region = try await runner.select(image: image, key: key, at: point)
                } else {
                    try await runner.prepareSelection(image: image, key: key)
                    region = nil
                }
                await slot.end()
                return region
            } catch {
                await slot.end()
                throw error
            }
        }
    }
}

/// The runner the next job uses (jobs already running keep theirs), and how many jobs' tasks haven't returned.
@MainActor @Observable final class RunnerSlot {
    @ObservationIgnored var runner: JobRunner?
    private(set) var activeJobs = 0

    /// Counts a job from the moment its task is created, so a cancel right after can't leave a gap.
    func begin() {
        activeJobs += 1
    }

    func end() {
        activeJobs -= 1
    }
}
