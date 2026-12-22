import Foundation

extension ModelRow {
    /// The note under an installed model that a better installed one replaces.
    public static func betterText(_ name: String) -> String {
        "\(name) is better and used instead. You can remove this one."
    }
}

extension ModelTable {
    /// The installed model that makes this one unnecessary: the one `ModelSelector` picks first instead of it (among
    /// the installed models, on this tier) for every task and style it serves, of the same engine and kind (Uncensored
    /// or not), doing all its tasks, ranked higher, on other files (never a twin, which goes with it), and measured at
    /// least as large for every kind of work this one is measured for at the tier's full size (else this one still
    /// makes that work at full size, as 4B does reference images at Extra large beside 9B). Nil when this one is still
    /// picked for anything, a selection fails (nothing is picked), or the picks differ. A smaller model kept as a
    /// memory fallback counts as unused: it is picked only when the better one doesn't fit.
    public static func betterInstalled(than variant: ModelVariant, installed: Set<String>, tier: MemoryTier,
                                       catalog: ModelCatalog) -> ModelVariant? {
        guard installed.contains(variant.id), let quality = variant.quality else { return nil }
        let styles = variant.isAdult ? Style.allCases.filter(\.isAdult) : [Style.standard]
        var picked: ModelVariant?
        for task in variant.tasks.sorted(by: { $0.rawValue < $1.rawValue }) {
            for style in styles {
                guard let chosen = try? ModelSelector.select(style: style, task: task, tier: tier, catalog: catalog,
                                                             installed: installed).preferred,
                      chosen.id != variant.id, picked == nil || picked?.id == chosen.id else { return nil }
                picked = chosen
            }
        }
        guard let better = picked, better.engine == variant.engine, better.isAdult == variant.isAdult,
              variant.tasks.isSubset(of: better.tasks), (better.quality ?? .good) > quality,
              Set(better.componentIDs) != Set(variant.componentIDs),
              coversFullSize(of: variant, with: better, tier: tier) else { return nil }
        return better
    }

    /// For each kind of work `variant` has peaks for, `better`'s largest measured side up to the tier's full size is
    /// at least `variant`'s.
    private static func coversFullSize(of variant: ModelVariant, with better: ModelVariant, tier: MemoryTier) -> Bool {
        let style: Style = variant.isAdult ? .adultPhoto : .standard
        return Set(variant.peaks.map(\.kind)).allSatisfy { kind in
            guard let side = WorkSizes.maxSide(tier: tier, kind: kind, style: style) else { return true }
            let largest = { (model: ModelVariant) in
                model.peaks.filter { $0.kind == kind && $0.side <= side }.map(\.side).max()
            }
            guard let own = largest(variant) else { return true }
            return (largest(better) ?? -1) >= own
        }
    }
}
