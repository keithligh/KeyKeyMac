import Foundation

// MARK: - Trilingual Localization (zh-HK / zh-CN / en) & Product Constants

public enum KeyKeyLocalization {
    public static let appVersion = "1.2.1"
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

    public struct ReverseLookupOption: Equatable {
        public let key: String
        public let label: String
    }

    /// Canonical Reverse Lookup order (1:1 with KeyKeyWin v1.1.4):
    /// Disabled default first, HK Cantonese built-in targets ahead of Cangjie / 5-Stroke /
    /// Bopomofo / Hanyu Pinyin, with LSHK Jyutping strictly last built-in.
    public static func builtInReverseLookupOptions(lang: String) -> [ReverseLookupOption] {
        return [
            ReverseLookupOption(key: "", label: t(lang, zhHK: "停用字根反查", zhCN: "停用字根反查", en: "Disabled")),
            ReverseLookupOption(key: "ReverseLookup-Generic-NewYale-cin", label: t(lang, zhHK: "反查新耶魯 (NewYale)", zhCN: "反查新耶鲁 (NewYale)", en: "Reverse Lookup: NewYale Cantonese")),
            ReverseLookupOption(key: "ReverseLookup-Cantonese-Yale", label: t(lang, zhHK: "反查粵語耶魯拼音 (Yale)", zhCN: "反查粤语耶鲁拼音 (Yale)", en: "Reverse Lookup: Cantonese Yale")),
            ReverseLookupOption(key: "ReverseLookup-Cantonese-SidneyLau", label: t(lang, zhHK: "反查劉錫祥拼音 (Sidney Lau)", zhCN: "反查刘锡祥拼音 (Sidney Lau)", en: "Reverse Lookup: Sidney Lau")),
            ReverseLookupOption(key: "ReverseLookup-Cantonese-EduHK", label: t(lang, zhHK: "反查教育學院拼音 (EduHK)", zhCN: "反查教育学院拼音 (EduHK)", en: "Reverse Lookup: EduHK / ILE")),
            ReverseLookupOption(key: "ReverseLookup-Generic-Relaxhk-cin", label: t(lang, zhHK: "反查鬆馳耶魯 (RelaxHK)", zhCN: "反查松驰耶鲁 (RelaxHK)", en: "Reverse Lookup: RelaxHK Cantonese")),
            ReverseLookupOption(key: "ReverseLookup-Generic-cj-cin", label: t(lang, zhHK: "反查倉頡三代", zhCN: "反查仓颉三代", en: "Reverse Lookup: Cangjie 3")),
            ReverseLookupOption(key: "ReverseLookup-Generic-cj5-hk-cin", label: t(lang, zhHK: "反查倉頡五代（香港）", zhCN: "反查仓颉五代（香港）", en: "Reverse Lookup: Cangjie 5 (HK)")),
            ReverseLookupOption(key: "ReverseLookup-Generic-stroke5-cin", label: t(lang, zhHK: "反查五筆畫", zhCN: "反查五笔画", en: "Reverse Lookup: 5-Stroke")),
            ReverseLookupOption(key: "ReverseLookup-Mandarin-bpmf-cin", label: t(lang, zhHK: "反查注音讀音", zhCN: "反查注音读音", en: "Reverse Lookup: Bopomofo")),
            ReverseLookupOption(key: "ReverseLookup-Mandarin-bpmf-cin-HanyuPinyin", label: t(lang, zhHK: "反查漢語拼音", zhCN: "反查汉语拼音", en: "Reverse Lookup: Hanyu Pinyin")),
            // Jyutping MUST always be last built-in target!
            ReverseLookupOption(key: "ReverseLookup-Cantonese-Jyutping", label: t(lang, zhHK: "反查粵語粵拼 (Jyutping)", zhCN: "反查粤语粤拼 (Jyutping)", en: "Reverse Lookup: Cantonese Jyutping"))
        ]
    }

    /// Canonical Reverse Lookup list shared 1:1 between `KeyKeyPreferences` and `KeyKeyInputController.menu()`:
    /// 12 built-in entries (Disabled first, LSHK Jyutping last) + any user custom `.cin` tables as `ReverseLookup-<id>`.
    public static func reverseLookupOptions(
        lang: String,
        customModules: [(id: String, localizedName: String)]
    ) -> [ReverseLookupOption] {
        var opts = builtInReverseLookupOptions(lang: lang)
        let builtInIds = Set(KeyKeyCinHelper.builtInOrderedModuleIds)
        let prefix = t(lang, zhHK: "反查：", zhCN: "反查：", en: "Reverse Lookup: ")
        var seenKeys = Set(opts.map { $0.key })
        for mod in customModules where !mod.id.isEmpty && !builtInIds.contains(mod.id) {
            let key = "ReverseLookup-\(mod.id)"
            if seenKeys.insert(key).inserted {
                opts.append(ReverseLookupOption(key: key, label: prefix + mod.localizedName))
            }
        }
        return opts
    }

    public static func reverseLookupOneKeyHelperNote(lang: String) -> String {
        return t(
            lang,
            zhHK: "註：「反查」於送出中文字後自動顯示字根／讀音提示；「一點通」按 ` 後可輸入 c倉頡／速成碼（支援 * / ? 萬用字元）、y粵拼／耶魯、p漢語拼音、b注音、u萬國碼或 =算式。",
            zhCN: "注：“反查”于送出中文字后自动显示字根／读音提示；“一点通”按 ` 后可输入 c仓颉／速成码（支持 * / ? 通配符）、y粤拼／耶鲁、p汉语拼音、b注音、u万国码或 =算式。",
            en: "Tip: Reverse Lookup shows code/reading tooltips after committing; OneKey (`) supports c<Cangjie/Quick, * ? wildcards>, y<Jyutping/Yale>, p<Pinyin>, b<Bopomofo>, u<Unicode>, and =<math>."
        )
    }

    /// Canonical single-character status badge for each input method (1:1 with KeyKeyWin v1.1.4).
    public static func inputMethodBadge(identifier: String, localizedName: String = "") -> String {
        let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if id == "SmartCantonese" { return "粵" }
        if id == "Generic-Relaxhk-cin" { return "鬆" }
        if id == "Generic-NewYale-cin" { return "耶" }
        if id == "BlendedMixed" { return "混" }
        if id.localizedCaseInsensitiveContains("simplex") { return "速" }
        if id.localizedCaseInsensitiveContains("stroke5") { return "筆" }
        if id == "HanyuPinyin" { return "拼" }
        if id.localizedCaseInsensitiveContains("cj") { return "倉" }
        if id.localizedCaseInsensitiveContains("Mandarin") { return "注" }

        if id.isEmpty {
            let name = localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            if name == "智慧粵語" || name == "智慧粤语" || name == "Smart Cantonese" { return "粵" }
            if name.contains("鬆馳") || name.contains("松驰") || name.localizedCaseInsensitiveContains("RelaxHK") { return "鬆" }
            if name.contains("新耶魯") || name.contains("新耶鲁") || name.localizedCaseInsensitiveContains("NewYale") { return "耶" }
            if name.contains("混合") || name.localizedCaseInsensitiveContains("Mixed") { return "混" }
            if name.contains("速成") || name.localizedCaseInsensitiveContains("Quick") { return "速" }
            if name.contains("五筆畫") || name.contains("五笔画") || name.localizedCaseInsensitiveContains("5-Stroke") { return "筆" }
            if name == "漢語拼音" || name == "汉语拼音" || name.localizedCaseInsensitiveContains("Hanyu Pinyin") { return "拼" }
            if name.contains("倉頡") || name.contains("仓颉") || name.localizedCaseInsensitiveContains("Cangjie") { return "倉" }
            if name.contains("注音") || name.localizedCaseInsensitiveContains("Phonetic") { return "注" }
        }

        for scalar in localizedName.unicodeScalars {
            let v = scalar.value
            if (v >= 0x3400 && v <= 0x9FFF) || (v >= 0xF900 && v <= 0xFAFF) {
                return String(scalar)
            }
        }
        return "泛"
    }

    public static func genericShiftUppercaseLabel(lang: String) -> String {
        return t(
            lang,
            zhHK: "按 Shift + 字母輸出大寫英文",
            zhCN: "按 Shift + 字母输出大写英文",
            en: "Shift + Letter outputs uppercase English"
        )
    }

    public static func cantoneseInitialAbbrevLabel(lang: String) -> String {
        return t(
            lang,
            zhHK: "首字母簡拼（如 mgs → 唔該晒、tst → 尖沙咀、dlc → 凍檸茶）",
            zhCN: "首字母简拼（如 mgs → 唔该晒、tst → 尖沙咀、dlc → 冻柠茶）",
            en: "Initial abbreviations (e.g. mgs → 唔該晒, tst → 尖沙咀, dlc → 凍檸茶)"
        )
    }

    public static func cantoneseMixedAbbrevLabel(lang: String) -> String {
        return t(
            lang,
            zhHK: "首字母混拼（如 dunglc → 凍檸茶、gwongdw → 廣東話）",
            zhCN: "首字母混拼（如 dunglc → 冻柠茶、gwongdw → 广东话）",
            en: "Mixed abbreviations (e.g. dunglc → 凍檸茶, gwongdw → 廣東話)"
        )
    }

    public static func englishTranslationToggleLabel(lang: String) -> String {
        return t(
            lang,
            zhHK: "打英文單字直出粵語／繁體翻譯候選（如 but → 但係、forget → 唔記得、lift → 𨋢）",
            zhCN: "打英文单词直出粤语／繁体翻译候选（如 but → 但係、forget → 唔記得、lift → 𨋢）",
            en: "English-to-Cantonese/Traditional translation candidates (e.g. but → 但係, forget → 唔記得, lift → 𨋢)"
        )
    }

    public static func defaultPhraseReadingMode(forPrimaryInputMethod primary: String) -> String {
        if primary == "HanyuPinyin" {
            return "Pinyin"
        }
        if primary == "SmartMandarin" || primary == "TraditionalMandarin" {
            return "Phonetic"
        }
        return "Cantonese"
    }

    public static func phraseScopeNote(lang: String) -> String {
        return t(
            lang,
            zhHK: "適用於「智慧粵語」、「漢語拼音」及「好打注音」整句詞庫（單字碼表如新耶魯、鬆馳耶魯、倉頡、速成及五筆畫於開啟常用度排序時會自動記憶字序）。",
            zhCN: "适用于“智慧粤语”、“汉语拼音”及“好打注音”整句词库（单字码表如新耶鲁、松驰耶鲁、仓颉、速成及五笔画于开启常用度排序时会自动记忆字序）。",
            en: "Applies to Smart Cantonese, Hanyu Pinyin & Smart Phonetic phrase decoding (.cin tables such as NewYale, RelaxHK, Cangjie, Quick & 5-Stroke learn character order when dynamic frequency is enabled)."
        )
    }

    public static func builtInModuleDisplayName(moduleId: String, lang: String) -> String {
        switch moduleId {
        case "SmartCantonese":
            return t(lang, zhHK: "智慧粵語", zhCN: "智慧粤语", en: "Smart Cantonese")
        case "BlendedMixed":
            return t(lang, zhHK: "混合輸入（倉頡＋粵語＋英譯）", zhCN: "混合输入（仓颉＋粤语＋英译）", en: "Mixed (Cangjie + Cantonese + EN)")
        case "Generic-NewYale-cin":
            return t(lang, zhHK: "新耶魯（單字碼表）", zhCN: "新耶鲁（单字码表）", en: "NewYale (Single-Char Table)")
        case "Generic-Relaxhk-cin":
            return t(lang, zhHK: "鬆馳耶魯", zhCN: "松驰耶鲁", en: "RelaxHK Cantonese (鬆馳耶魯)")
        case "Generic-simplex-cin":
            return t(lang, zhHK: "速成三代", zhCN: "速成三代", en: "Quick 3")
        case "Generic-cj-cin":
            return t(lang, zhHK: "倉頡三代", zhCN: "仓颉三代", en: "Cangjie 3")
        case "Generic-simplex5-hk-cin":
            return t(lang, zhHK: "速成五代（香港）", zhCN: "速成五代（香港）", en: "Quick 5 (HK)")
        case "Generic-cj5-hk-cin":
            return t(lang, zhHK: "倉頡五代（香港）", zhCN: "仓颉五代（香港）", en: "Cangjie 5 (HK)")
        case "Generic-stroke5-cin":
            return t(lang, zhHK: "五筆畫", zhCN: "五笔画", en: "5-Stroke")
        case "HanyuPinyin":
            return t(lang, zhHK: "漢語拼音", zhCN: "汉语拼音", en: "Hanyu Pinyin")
        case "SmartMandarin":
            return t(lang, zhHK: "好打注音", zhCN: "好打注音", en: "Smart Phonetic")
        case "TraditionalMandarin":
            return t(lang, zhHK: "傳統注音", zhCN: "传统注音", en: "Traditional Phonetic")
        default:
            return moduleId
        }
    }

    public static func genericBuiltInSubtitle(moduleId: String, lang: String) -> String {
        switch moduleId {
        case "Generic-Relaxhk-cin":
            return t(
                lang,
                zhHK: "Keith Li 基於耶魯個人修訂的 .cin 碼表，提供寬鬆拼法容錯，接受多種常見廣東話懶音變體。",
                zhCN: "Keith Li 基于耶鲁个人修订的 .cin 码表，提供宽松拼法容错，接受多种常见广东话懒音变体。",
                en: "Keith Li's personal Yale-derived Cantonese .cin table with relaxed spelling tolerance accepting common lazy-sound (懶音) variants."
            )
        case "Generic-NewYale-cin":
            return t(
                lang,
                zhHK: "多習慣香港粵語單字 .cin 碼表，融合耶魯、劉錫祥、港式英文拼法、教院及廣東拼音（LSHK 粵拼置於末位）。",
                zhCN: "多习惯香港粤语单字 .cin 码表，融合耶鲁、刘锡祥、港式英文拼法、教院及广东拼音（LSHK 粤拼置于末位）。",
                en: "Multi-habit Hong Kong Cantonese single-character .cin table uniting Yale, Sidney Lau, HK English spellings, EduHK, and Guangdong (LSHK Jyutping last)."
            )
        default:
            return ""
        }
    }

    public static let appearancePreviewReading = "m goi sai"
    public static let appearancePreviewCandidates = ["唔該晒", "唔該", "唔好意思"]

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

    public struct CharacterSetOption: Equatable {
        public let key: String
        public let label: String
    }

    public static func characterSetOptions(lang: String, defaultKey: String = "BIG5-HKSCS") -> [CharacterSetOption] {
        let hkscsOpt = CharacterSetOption(
            key: "BIG5-HKSCS",
            label: defaultKey == "BIG5-HKSCS"
                ? t(lang, zhHK: "常用字集（Big5 + 香港 HKSCS，隱藏生僻字，預設）", zhCN: "常用字符集（Big5 + 香港 HKSCS，隐藏生僻字，默认）", en: "Big5 + Hong Kong HKSCS (Hide Rare Ext-A/B+, Default)")
                : t(lang, zhHK: "常用字集（Big5 + 香港 HKSCS，隱藏生僻字）", zhCN: "常用字符集（Big5 + 香港 HKSCS，隐藏生僻字）", en: "Big5 + Hong Kong HKSCS (Hide Rare Ext-A/B+)")
        )
        let allUniOpt = CharacterSetOption(
            key: "",
            label: defaultKey == ""
                ? t(lang, zhHK: "全部 Unicode 字元（預設）", zhCN: "全部 Unicode 字符（默认）", en: "All Unicode Characters (Default)")
                : t(lang, zhHK: "全部 Unicode 字元", zhCN: "全部 Unicode 字符", en: "All Unicode Characters")
        )
        let big5Opt = CharacterSetOption(
            key: "BIG-5",
            label: defaultKey == "BIG-5"
                ? t(lang, zhHK: "僅傳統 Big5 字集（預設）", zhCN: "仅传统 Big5 字符集（默认）", en: "Traditional Big5 Only (Default)")
                : t(lang, zhHK: "僅傳統 Big5 字集", zhCN: "仅传统 Big5 字符集", en: "Traditional Big5 Only")
        )
        if defaultKey == "" {
            return [allUniOpt, hkscsOpt, big5Opt]
        }
        return [hkscsOpt, allUniOpt, big5Opt]
    }

    public static func normalizeCharacterSetEncoding(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed.caseInsensitiveCompare("BIG5-HKSCS") == .orderedSame {
            return "BIG5-HKSCS"
        }
        if trimmed.caseInsensitiveCompare("BIG-5") == .orderedSame {
            return "BIG-5"
        }
        return trimmed
    }

    public struct AssociatedPhraseModeOption: Equatable {
        public let key: String
        public let label: String
    }

    /// Canonical Associated Phrase Lexicon Mode order (1:1 with KeyKeyWin v1.1.4):
    /// Cantonese Everyday default first, Traditional Written Chinese second.
    public static func associatedPhraseModes(lang: String) -> [AssociatedPhraseModeOption] {
        return [
            AssociatedPhraseModeOption(
                key: "Cantonese",
                label: t(lang, zhHK: "廣東話口語優先（預設）", zhCN: "广东话口语优先（默认）", en: "Cantonese Everyday (Default)")
            ),
            AssociatedPhraseModeOption(
                key: "Written",
                label: t(lang, zhHK: "傳統書面語", zhCN: "传统书面语", en: "Traditional Written Chinese")
            )
        ]
    }

    public static func normalizeAssociatedPhraseMode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.caseInsensitiveCompare("Written") == .orderedSame {
            return "Written"
        }
        return "Cantonese"
    }

    public struct CandidateColorOption: Equatable {
        public let key: String
        public let label: String
    }

    public static func candidateColorPresets(lang: String) -> [CandidateColorOption] {
        return [
            CandidateColorOption(key: "", label: t(lang, zhHK: "跟隨主題預設", zhCN: "跟随主题默认", en: "Theme Default")),
            CandidateColorOption(key: "Purple", label: t(lang, zhHK: "紫色 (Purple)", zhCN: "紫色 (Purple)", en: "Purple")),
            CandidateColorOption(key: "Blue", label: t(lang, zhHK: "藍色 (Blue)", zhCN: "蓝色 (Blue)", en: "Blue")),
            CandidateColorOption(key: "Green", label: t(lang, zhHK: "綠色 (Green)", zhCN: "绿色 (Green)", en: "Green")),
            CandidateColorOption(key: "Red", label: t(lang, zhHK: "紅色 (Red)", zhCN: "红色 (Red)", en: "Red")),
            CandidateColorOption(key: "Orange", label: t(lang, zhHK: "橙色 (Orange)", zhCN: "橙色 (Orange)", en: "Orange")),
            CandidateColorOption(key: "Yellow", label: t(lang, zhHK: "黃色 (Yellow)", zhCN: "黄色 (Yellow)", en: "Yellow")),
            CandidateColorOption(key: "Black", label: t(lang, zhHK: "黑色 (Black)", zhCN: "黑色 (Black)", en: "Black")),
            CandidateColorOption(key: "DarkGray", label: t(lang, zhHK: "深灰 (DarkGray)", zhCN: "深灰 (DarkGray)", en: "Dark Gray")),
            CandidateColorOption(key: "LightGray", label: t(lang, zhHK: "淺灰 (LightGray)", zhCN: "浅灰 (LightGray)", en: "Light Gray")),
            CandidateColorOption(key: "White", label: t(lang, zhHK: "白色 (White)", zhCN: "白色 (White)", en: "White"))
        ]
    }

    // MARK: - Owner-Only Data Permission Warning

    /// Localized non-modal warning shown when startup/preferences permission migration could
    /// not fully enforce owner-only (0700/0600) access. `representativePaths` are root-relative
    /// (no file contents or secrets). Callers must not display this when the migration is clean.
    public static func userDataPermissionWarning(
        lang: String,
        changedCount: Int,
        failureCount: Int,
        residualACLCount: Int,
        skippedCount: Int,
        incomplete: Bool,
        representativePaths: [String]
    ) -> String {
        let pathList = representativePaths.isEmpty ? "—" : representativePaths.prefix(3).joined(separator: ", ")
        let limitZhHK = incomplete ? "；已達檢查上限，部分項目未檢查" : ""
        let limitZhCN = incomplete ? "；已达检查上限，部分项目未检查" : ""
        let limitEn = incomplete ? "; inspection stopped at the safety limit" : ""
        return t(
            lang,
            zhHK: "部分 KeyKey 使用者資料仍未能設定為只限擁有者存取（已修正 \(changedCount) 項、失敗 \(failureCount) 項、ACL 殘留 \(residualACLCount) 項、略過 \(skippedCount) 項\(limitZhHK)）。請檢查：\(pathList)。資料未被刪除，應用程式仍可正常使用。",
            zhCN: "部分 KeyKey 用户数据仍未能设置为仅限所有者访问（已修正 \(changedCount) 项、失败 \(failureCount) 项、ACL 残留 \(residualACLCount) 项、跳过 \(skippedCount) 项\(limitZhCN)）。请检查：\(pathList)。数据未被删除，应用程序仍可正常使用。",
            en: "Some KeyKey user data could not be restricted to owner-only access (fixed \(changedCount), failed \(failureCount), residual ACL \(residualACLCount), skipped \(skippedCount)\(limitEn)). Please check: \(pathList). No data was deleted and the app remains usable."
        )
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
