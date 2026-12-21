import Darwin
import Foundation

public protocol MemoryProbe: Sendable {
    var physicalMemory: UInt64 { get }
    /// Memory that could be used right now without swapping: free + inactive + purgeable pages.
    func availableMemory() -> UInt64
}

public struct SystemMemoryProbe: MemoryProbe {
    public init() {}

    public var physicalMemory: UInt64 { ProcessInfo.processInfo.physicalMemory }

    public func availableMemory() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        // `mach_host_self()` adds a send right on every call, so it is released again when the read is done.
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pages = UInt64(stats.free_count) + UInt64(stats.inactive_count) + UInt64(stats.purgeable_count)
        return min(pages * UInt64(vm_kernel_page_size), physicalMemory)
    }
}
