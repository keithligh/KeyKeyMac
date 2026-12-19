import Foundation

// MARK: - Trilingual Localization (zh-HK / zh-CN / en) & Product Constants

public enum KeyKeyLocalization {
    public static let appVersion = "1.0.16"
    public static let authorLinkedInURL = "https://www.linkedin.com/in/keithlihk/"
    public static let authorWebsiteURL = "https://keithli.com/"
    public static let githubRepoURL = "https://github.com/keithligh/KeyKeyMac"
    public static let githubReleasesPageURL = "https://github.com/keithligh/KeyKeyMac/releases"
    public static let githubReleasesApiURL = "https://api.github.com/repos/keithligh/KeyKeyMac/releases/latest"

    public static func normalizeUiLanguage(_ tag: String) -> String {
        let lower = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        if lower.hasPrefix("en") { return "en" }
        if lower.hasPrefix("zh-cn") || lower.hasPrefix("zh-sg") || lower.hasPrefix("zh-hans") {
            return "zh-CN"
        }
        return "zh-HK"
    }

    public static func isEnglish(_ tag: String) -> Bool {
        return normalizeUiLanguage(tag) == "en"
    }

    public static func isSimplifiedChinese(_ tag: String) -> Bool {
        return normalizeUiLanguage(tag) == "zh-CN"
    }

    public static func t(_ lang: String, zhHK: String, zhCN: String, en: String) -> String {
        switch normalizeUiLanguage(lang) {
        case "en": return en
        case "zh-CN": return zhCN
        default: return zhHK
        }
    }

    /// Canonical Cantonese Romanization Scheme order:
    /// NewYale default, and LSHK Jyutping MUST ALWAYS BE LAST!
    public struct SchemeOption: Equatable {
        public let key: String
        public let label: String
    }

    public static func cantoneseSchemes(lang: String) -> [SchemeOption] {
        return [
            SchemeOption(
                key: "NewYale",
                label: t(lang, zhHK: "新耶魯（推薦，兼容香港日常拼法）", zhCN: "新耶鲁（推荐，兼容香港日常拼法）", en: "NewYale (Default, Multi-Habit HK)")
            ),
            SchemeOption(
                key: "Yale",
                label: t(lang, zhHK: "耶魯拼音 (Yale)", zhCN: "耶鲁拼音 (Yale)", en: "Yale Romanization")
            ),
            SchemeOption(
                key: "SidneyLau",
                label: t(lang, zhHK: "劉錫祥拼音 (Sidney Lau)", zhCN: "刘锡祥拼音 (Sidney Lau)", en: "Sidney Lau")
            ),
            SchemeOption(
                key: "EduHK",
                label: t(lang, zhHK: "教院拼音 (EduHK)", zhCN: "教院拼音 (EduHK)", en: "EduHK (ILE)")
            ),
            // Jyutping MUST always be last!
            SchemeOption(
                key: "Jyutping",
                label: t(lang, zhHK: "粵拼 (LSHK Jyutping)", zhCN: "粤拼 (LSHK Jyutping)", en: "LSHK Jyutping")
            )
        ]
    }

    public struct PunctuationStyleOption: Equatable {
        public let key: String
        public let label: String
    }

    public static func punctuationStyles(lang: String) -> [PunctuationStyleOption] {
        return [
            PunctuationStyleOption(
                key: "",
                label: t(lang, zhHK: "全形中文標點（預設）", zhCN: "全角中文标点（默认）", en: "Full-Width Chinese Punctuation (Default)")
            ),
            PunctuationStyleOption(
                key: "Punctuations-cj-mixedwidth-cin",
                label: t(lang, zhHK: "混合標點（常用中文 + 半形符號）", zhCN: "混合标点（常用中文 + 半角符号）", en: "Mixed-Width Punctuation")
            ),
            PunctuationStyleOption(
                key: "Punctuations-cj-halfwidth-cin",
                label: t(lang, zhHK: "半形英文標點", zhCN: "半角英文标点", en: "Half-Width ASCII Punctuation")
            )
        ]
    }

    /// Dynamically omits `(Shift)` from status/popup menu labels when bare Shift toggle is disabled.
    public static func alphanumericToggleMenuLabel(
        lang: String,
        isAlphanumeric: Bool,
        ignoreShiftToggle: Bool,
        capsLockAlphanumeric: Bool
    ) -> String {
        let base = isAlphanumeric
            ? t(lang, zhHK: "切換至中文模式", zhCN: "切换至中文模式", en: "Switch to Chinese Mode")
            : t(lang, zhHK: "切換至英數模式", zhCN: "切换至英数模式", en: "Switch to English Mode")
        if ignoreShiftToggle || capsLockAlphanumeric {
            return base
        }
        return "\(base) (Shift)"
    }
}
