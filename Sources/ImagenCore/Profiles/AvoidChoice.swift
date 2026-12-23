/// Avoid (Z-Image Base only): fixed phrases added to the model's negative prompt, chosen in the Characters and details
/// menu. There is no free text on purpose: a negative prompt that steers away from adulthood or an adult body steers
/// toward youth, so every phrase is about the picture's look, never a person's age or body (`AvoidChoiceTests`).
public enum AvoidChoice: String, CaseIterable, Sendable, Hashable {
    case plasticSkin
    case cartoonLook
    case oversaturated
    case harshLight
    case busyBackground
    case grain
    case extraPeople

    /// The menu item.
    public var title: String {
        switch self {
        case .plasticSkin: return "Plastic skin"
        case .cartoonLook: return "Cartoon look"
        case .oversaturated: return "Oversaturated colours"
        case .harshLight: return "Harsh light"
        case .busyBackground: return "Busy background"
        case .grain: return "Grain and noise"
        case .extraPeople: return "Extra people"
        }
    }

    /// What the negative prompt gets.
    public var phrase: String {
        switch self {
        case .plasticSkin: return "plastic skin, airbrushed skin, waxy skin"
        case .cartoonLook: return "cartoon, anime, illustration, 3d render"
        case .oversaturated: return "oversaturated, overexposed, garish colours"
        case .harshLight: return "harsh flash, harsh shadows"
        case .busyBackground: return "cluttered background, busy background"
        case .grain: return "film grain, noise, grainy"
        case .extraPeople: return "extra people, crowd, duplicate person"
        }
    }
}
