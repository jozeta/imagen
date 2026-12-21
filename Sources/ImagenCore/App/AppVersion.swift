import Foundation

/// The app's version, from the bundled `VERSION` (a copy of the repo's `VERSION`, kept identical by a test).
public enum AppVersion {
    public static let current: String = {
        guard let url = Bundle.module.url(forResource: "VERSION", withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("The bundled VERSION file is missing")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }()
}
