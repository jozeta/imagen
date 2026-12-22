import Foundation

extension ModelRow {
    /// The note under an installed model that a better installed one replaces.
    public static func betterText(_ name: String) -> String {
        "\(name) is better and used instead. You can remove this one."
    }
}

extension ModelTable {
    /// The installed model that makes this one unnecessary: of the same engine and kind (Uncensored or not), doing all
    /// its tasks, ranked higher, and chosen first instead of it for every task and style it serves on this tier
    /// (`ModelSelector` among the installed models). Nil when this model is still picked first for anything, or no
    /// such model is installed. A smaller model kept as a memory fallback counts as unused: it is picked only when the
    /// better one doesn't fit.
    public static func betterInstalled(than variant: ModelVariant, installed: Set<String>, tier: MemoryTier,
                                       catalog: ModelCatalog) -> ModelVariant? {
        guard installed.contains(variant.id), let quality = variant.quality else { return nil }
        let candidates = catalog.variants.filter { other in
            installed.contains(other.id) && other.id != variant.id && other.engine == variant.engine
                && other.isAdult == variant.isAdult && variant.tasks.isSubset(of: other.tasks)
                && (other.quality ?? .good) > quality
        }
        guard !candidates.isEmpty else { return nil }
        let styles = variant.isAdult ? Style.allCases.filter(\.isAdult) : [Style.standard]
        for task in variant.tasks {
            for style in styles {
                guard let chosen = try? ModelSelector.select(style: style, task: task, tier: tier, catalog: catalog,
                                                             installed: installed).preferred else { continue }
                if chosen.id == variant.id { return nil }
            }
        }
        // The best of them; among equals, the catalog's first.
        return candidates.max { ($0.quality ?? .good) < ($1.quality ?? .good) }.flatMap { best in
            candidates.first { $0.quality == best.quality }
        }
    }
}
