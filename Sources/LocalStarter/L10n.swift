import Foundation

/// Minimal two-language localization. English is the base language, German is
/// selected automatically when it is the user's preferred system language.
enum L10n {
    static let isGerman: Bool = {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("de") ?? false
    }()

    static func t(_ english: String, _ german: String) -> String {
        isGerman ? german : english
    }
}
