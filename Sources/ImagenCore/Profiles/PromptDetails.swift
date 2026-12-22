/// The Details menu beside an Adult style: short phrases that add an outfit, a setting, the light or the framing to the
/// description. None names an age, a body size, school or a child (`AdultExtrasTests.testNoDetailMentionsAgeOrABody`).
public enum PromptDetails {
    public struct Group: Equatable, Sendable {
        public let name: String
        public let phrases: [String]
    }

    public static let groups: [Group] = [
        Group(name: "Outfit", phrases: [
            "black lace lingerie", "silk robe", "evening gown", "leather jacket", "oversized shirt", "swimsuit",
            "business suit", "nothing but jewellery",
        ]),
        Group(name: "Setting", phrases: [
            "hotel room", "sunlit bedroom", "beach at sunset", "art studio", "rooftop at night", "forest clearing",
            "luxury bathroom", "vintage lounge",
        ]),
        Group(name: "Lighting", phrases: [
            "soft window light", "golden hour", "candlelight", "neon glow", "dramatic rim light", "low-key studio light",
            "overcast daylight",
        ]),
        Group(name: "Framing", phrases: [
            "portrait", "full-length shot", "close-up", "from behind", "over-the-shoulder view", "wide shot",
            "low angle",
        ]),
    ]
}
