extension StudioState {
    /// The chosen profile's style. Setting it chooses its profile as well.
    public var style: Style {
        get { chosenStyles[profile] ?? profile.defaultStyle }
        set {
            chosenStyles[newValue.profile] = newValue
            // Reported once: here when the profile stays, else by `profile`'s didSet, which reads this new style.
            if profile == newValue.profile { onChoiceChange?(newValue) } else { profile = newValue.profile }
        }
    }

    /// Puts back the choices of an earlier launch, without reporting them.
    public func restoreChoices(profile: Profile, styles: [Profile: Style]) {
        let report = onChoiceChange
        onChoiceChange = nil
        chosenStyles = styles.filter { $0.key == $0.value.profile }
        self.profile = profile
        onChoiceChange = report
    }
}
