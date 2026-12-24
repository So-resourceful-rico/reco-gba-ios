import Foundation

/// Look up a user-facing string in the bundled Localizable.strings for the
/// active language (zh-Hans / zh-Hant / en / ja). Simplified Chinese is the
/// development language, so its strings fall back to the key itself.
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}
