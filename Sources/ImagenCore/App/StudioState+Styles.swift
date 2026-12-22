extension StudioState {
    /// Shown when "Use again" brings back an Adult-style image while Adult content is off.
    public static let adultStylesOffNote = "Uncensored styles are off in Settings."

    /// Why the reference strip, Improve and the edits are greyed out: an Adult style is chosen. Nil otherwise.
    public var adultBlockReason: String? {
        style.isAdult ? "Uncensored styles make images from text only." : nil
    }

    /// Puts back the style of an earlier launch, without reporting it. An Adult style while Adult content is off is the
    /// default style.
    public func restoreStyle(_ style: Style) {
        let report = onChoiceChange
        onChoiceChange = nil
        self.style = allowed(style)
        onChoiceChange = report
    }

    /// Settings → Adult content changed. Turning it off with an Adult style chosen falls back to the default style
    /// (saved like any other choice).
    public func setAdultContent(_ isOn: Bool) {
        // An Adult Improve stops first: its rewrite must not land under the default style.
        if !isOn, isImproving, style.isAdult { cancelImprove() }
        adultContent = isOn
        style = allowed(style)
        if !isOn, isRunning, jobIsAdult { cancel() }
    }

    /// The style, or the default style when it is an Adult style and Adult content is off.
    func allowed(_ style: Style) -> Style {
        style.isAdult && !adultContent ? .defaultStyle : style
    }
}
