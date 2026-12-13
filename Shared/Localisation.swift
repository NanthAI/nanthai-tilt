import Foundation

/// Use for labels constructed outside SwiftUI. Protocol values, stored
/// preferences, device names, window titles and typed text stay verbatim.
enum L10n {
    static func text(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }

    /// Only developer-owned patterns can be format strings. Arguments can be
    /// arbitrary user or remote text, including percent signs.
    static func format(_ pattern: StaticString, _ values: String...) -> String {
        String(format: text(String(describing: pattern)), arguments: values)
    }
}
