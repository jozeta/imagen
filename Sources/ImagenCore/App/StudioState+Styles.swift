extension StudioState {
    /// Shown when "Use again" brings back an Adult-style image while Adult content is off.
    public static let adultStylesOffNote = "Uncensored styles are off in Settings."

    /// Why the reference strip, Improve and the edits are greyed out: an Adult style is chosen. Nil otherwise, and for
    /// Replace on a stamped image (`editAllowsUncensored`).
    public var adultBlockReason: String? {
        guard style.isAdult else { return nil }
        guard mode == .edit, editTakesStyle else { return "Uncensored styles make images from text only." }
        if editTask == .instruct { return "Uncensored styles can't edit by instruction." }
        return editAllowsUncensored ? nil : "Uncensored styles can change only images imagen made on this Mac."
    }

    /// Replace may take an Adult style: Adult content is on and the opened file carries a stamp (the job proves it).
    var editAllowsUncensored: Bool {
        adultContent && mode == .edit && [.create, .replace].contains(editTask)
            && ProvenanceStamp.isWellFormed(sourceStamp ?? "")
    }

    /// The edit toolbar's Style menu works when any style it lists has a model: with an Uncensored style chosen and
    /// Z-Image missing, the user can still pick another.
    public var canChooseEditStyle: Bool {
        isAvailable(AppFeature(task: editTask == .create ? .replace : editTask))
            || (editAllowsUncensored && isAvailable(.adult))
    }

    /// The edit toolbar's Style menu: the Uncensored section only where `editAllowsUncensored`.
    public var editStyleGroups: [StyleGroup] {
        StyleGroup.menuGroups(adultContent: editAllowsUncensored)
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
