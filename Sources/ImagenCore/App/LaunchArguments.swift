import Foundation

/// What the command line asks for: the image files to open (`swift run Imagen <path>`) or the version
/// (`--version`).
public enum LaunchArguments {
    /// What `--version` prints.
    public static var versionLine: String { "imagen \(AppVersion.current)" }

    /// `--version` appears after the program name, and not as a user-defaults flag's value.
    public static func wantsVersion(_ arguments: [String]) -> Bool {
        var skipNext = false
        for argument in arguments.dropFirst() {
            if skipNext {
                skipNext = false
            } else if argument == "--version" {
                return true
            } else if argument.hasPrefix("-") {
                skipNext = takesValue(argument)
            }
        }
        return false
    }

    /// Paths after the program name that name existing regular files. A user-defaults flag (`-NS…`, `-Apple…`,
    /// `-com.…`) takes the next argument as its value; any other argument starting with "-" stands alone.
    public static func files(in arguments: [String]) -> [URL] {
        var files: [URL] = []
        var skipNext = false
        for argument in arguments.dropFirst() {
            if skipNext {
                skipNext = false
            } else if argument.hasPrefix("-") {
                skipNext = takesValue(argument)
            } else {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: argument, isDirectory: &isDirectory), !isDirectory.boolValue {
                    files.append(URL(fileURLWithPath: argument).standardizedFileURL)
                }
            }
        }
        return files
    }

    /// A user-defaults flag (`-NS…`, `-Apple…`, `-com.…`) takes the next argument as its value.
    private static func takesValue(_ flag: String) -> Bool {
        ["-NS", "-Apple", "-com."].contains { flag.hasPrefix($0) }
    }
}
