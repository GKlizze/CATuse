import Foundation
import Observation

/// The language of everything one can read. Views that show a text follow a change by themselves.
@Observable public final class Tongue {
    public enum Language: String, CaseIterable, Sendable {
        case uk, en
        /// Its own name, the same in every language.
        public var title: String { self == .uk ? "Українська" : "English" }
        /// Ukrainian for those who read it, English for everybody else.
        public static func system(_ preferred: [String] = Locale.preferredLanguages) -> Language { preferred.first?.hasPrefix("uk") == true ? .uk : .en }
    }
    public static let shared = Tongue()
    public var language = Language.system()
}

/// Both languages stand side by side where the text is used, so none can be forgotten.
public func tr(_ uk: String, _ en: String) -> String { Tongue.shared.language == .uk ? uk : en }
