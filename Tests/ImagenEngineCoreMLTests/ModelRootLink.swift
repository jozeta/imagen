import Darwin
import Foundation

/// The opt-in Neural Engine tests' helpers: a temporary models folder made of hard links, and the process's memory.
enum ModelRootLink {
    /// Hard-links every file of `source` into `destination` (same volume), copying the small marker. Compiled caches
    /// aren't carried over: each run compiles into its own folder, never the user's.
    static func link(_ source: URL, into destination: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        let enumerator = manager.enumerator(at: source, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = enumerator?.nextObject() as? URL {
            let relative = String(url.path.dropFirst(source.path.count + 1))
            let target = destination.appendingPathComponent(relative)
            if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                if url.lastPathComponent.hasSuffix(".mlmodelc") {
                    enumerator?.skipDescendants()
                    continue
                }
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if url.lastPathComponent.hasPrefix(".imagen-compiled") {
                continue
            } else if url.lastPathComponent.hasPrefix(".imagen") {
                try manager.copyItem(at: url, to: target)
            } else {
                try manager.linkItem(at: url, to: target)
            }
        }
    }

    /// The process's physical footprint now and its peak so far (`TASK_VM_INFO`).
    static func footprint() -> (current: UInt64, peak: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (info.phys_footprint, UInt64(info.ledger_phys_footprint_peak))
    }
}

/// Counts calls across threads.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}
