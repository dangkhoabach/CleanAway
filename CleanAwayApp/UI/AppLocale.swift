import Foundation

/// In-app language override, independent of System Settings > Language &
/// Region. Views use `LocalizedStringKey` everywhere, so overriding `\.locale` on the root views in
/// `CleanAwayApp.swift` is enough to make the switch take effect.
enum AppLocale: String, CaseIterable, Identifiable {
    case en, vi

    var id: Self { self }

    var locale: Locale { Locale(identifier: rawValue) }

    /// Falls back to the system's language exactly once, on first launch,
    /// before the user has picked anything in Settings.
    static var systemDefault: AppLocale {
        Locale.current.language.languageCode?.identifier == "vi" ? .vi : .en
    }

    /// The language picked in Settings. Same key as the
    /// `@AppStorage("languagePreference")` there.
    static var selected: AppLocale {
        UserDefaults.standard.string(forKey: "languagePreference").flatMap(AppLocale.init(rawValue:)) ?? systemDefault
    }

    /// The `.lproj` bundle of the in-app language, for `String(localized:bundle:)`.
    /// `String(localized:)` alone reads the *system* language and ignores the
    /// `\.locale` override the views get (its `locale:` parameter only formats
    /// numbers, it does not pick the table), so anything built as a `String`
    /// (notification text, status messages, validation) goes through this.
    /// `en.lproj` holds only the English plurals; a key it doesn't have comes
    /// back as itself, the English text, whatever the system language is.
    static var bundle: Bundle { selected.words }

    var words: Bundle { Bundle.main.path(forResource: rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main }
}

extension Date {
    /// In the language picked in Settings: `formatted(date:time:)` alone
    /// follows the system's, so a Vietnamese page showed English months.
    func inAppLanguage(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: AppLocale.selected.locale))
    }
}
