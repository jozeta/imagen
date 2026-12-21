import Foundation

/// The image files named on the command line (`swift run Imagen <path>`).
public enum LaunchArguments {
    /// Paths after the program name that name existing regular files. A user-defaults flag (`-NS…`, `-Apple…`,
    /// `-com.…`) takes the next argument as its value; any other argument starting with "-" stands alone.
    public static func files(in arguments: [String]) -> [URL] {
        var files: [URL] = []
        var skipNext = false
        for argument in arguments.dropFirst() {
            if skipNext {
                skipNext = false
            } else if argument.hasPrefix("-") {
                skipNext = ["-NS", "-Apple", "-com."].contains { argument.hasPrefix($0) }
            } else {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: argument, isDirectory: &isDirectory), !isDirectory.boolValue {
                    files.append(URL(fileURLWithPath: argument).standardizedFileURL)
                }
            }
        }
        return files
    }
}
