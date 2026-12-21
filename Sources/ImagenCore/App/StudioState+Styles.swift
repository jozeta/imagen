extension StudioState {
    /// Puts back the style of an earlier launch, without reporting it.
    public func restoreStyle(_ style: Style) {
        let report = onChoiceChange
        onChoiceChange = nil
        self.style = style
        onChoiceChange = report
    }
}
