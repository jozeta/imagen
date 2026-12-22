import Foundation

extension AppServices {
    /// The installed models that go with `variant` when it is removed (the same files in another form).
    public func twinNames(of variant: ModelVariant) -> [String] {
        store.twins(of: variant, in: catalog).map(\.displayName)
    }
}
