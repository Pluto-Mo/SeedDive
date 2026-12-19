import Foundation

/// Interface language is separate from the speech recognizer and the model's
/// reply. Never translate user input, target names, snippets, or replay text.
public enum SeedLanguage {
    public static let chinese: Bool = {
        let language = ProcessInfo.processInfo.environment["SEEDDIVE_LANGUAGE"]
            ?? Locale.preferredLanguages.first ?? "zh-Hans"
        return language.lowercased().hasPrefix("zh")
    }()
}

public func tr(_ zh: String, _ en: String) -> String {
    SeedLanguage.chinese ? zh : en
}

extension LocalSpeechModel {
    public var displayNote: String {
        guard SeedLanguage.chinese else { return note }
        switch id {
        case "parakeet:v3": return "适合 25 种欧洲语言。"
        case "canary:180m-flash": return "英语、法语、德语和西班牙语。"
        case "whisper:small": return "包体较小，支持中文等 99 种语言。"
        case "whisper:turbo": return "支持中文等 99 种语言，最多使用 4 GB 内存。"
        default: return note
        }
    }
}
