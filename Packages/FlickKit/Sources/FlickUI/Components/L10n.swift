import Foundation

/// FlickUI's user-visible text, looked up in its String Catalog
/// (`Resources/Localizable.xcstrings`, `Bundle.module`): `Text(L("Add a server"))`,
/// `FlickButton(L("Try again"))`, `show(L("Saved"))`. A bare literal in a
/// package resolves against the app's bundle, never this catalog, so every
/// literal a person can read goes through `L`. Interpolations become format
/// arguments (`L("Remove \(name)?")` is the key `Remove %@?`). Data from
/// servers (titles, names) is shown as is, never through `L`.
func L(_ text: String.LocalizationValue, comment: StaticString? = nil) -> String {
    String(localized: text, bundle: .module, comment: comment)
}
