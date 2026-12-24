import Foundation
import VelosOCRKit

/// 翻译的语言规则
enum LanguageRules {
    /// Apple 系统翻译支持的语言（与 LanguageAvailability().supportedLanguages 一致：20 种）
    static let appleSupported: [TranslateLanguage] = [
        .simplifiedChinese, .traditionalChinese, .english, .japanese, .korean, .french, .german, .spanish,
        .portuguese, .italian, .russian, .ukrainian, .arabic, .hindi, .indonesian, .vietnamese, .thai,
        .turkish, .dutch, .polish,
    ]

    /// 默认目标语言：原文是中文 → 英文；其他语言 → 简体中文
    static func defaultTarget(for source: TranslateLanguage?) -> TranslateLanguage {
        source?.isChinese == true ? .english : .simplifiedChinese
    }

    /// 中文译文统一写法。Apple 翻译偶尔会在要求简体中文时混入繁体字（反之亦然），句子之间还总留一个空格：
    /// 字形转成目标的（系统自带的繁简转换，离线），中文标点后面的空格去掉（弯引号和省略号英文也用，后面是汉字才去）
    static func normalizedChinese(_ text: String, target: TranslateLanguage) -> String {
        let transform: String
        switch target {
        case .simplifiedChinese: transform = "Hant-Hans"
        case .traditionalChinese: transform = "Hans-Hant"
        default: return text
        }
        return (text.applyingTransform(StringTransform(transform), reverse: false) ?? text)
            .replacingOccurrences(of: #"(?<=[。！？；：，、）》】」』])[ \u00A0]+|(?<=[”’…])[ \u00A0]+(?=\p{Han})"#, with: "", options: .regularExpression)
    }

    /// Apple 翻译会把原文的每个换行都变成空行，诗和清单就一行行散开了：行数对得上时，按原文的换行排回去
    static func keepingLineBreaks(of source: String, in translated: String) -> String {
        func lines(_ text: String) -> [Substring] { text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) }
        func isBlank(_ line: Substring) -> Bool { line.allSatisfy(\.isWhitespace) }
        let original = lines(source)
        var rest = lines(translated).filter { !isBlank($0) }[...]
        guard rest.count == original.count(where: { !isBlank($0) }) else { return translated }
        return original.map { isBlank($0) ? "" : rest.removeFirst() }.joined(separator: "\n")
    }

    /// 实际译成什么：选了就用选的，没选按上面的默认；和原文相同时换成另一种
    static func target(for source: TranslateLanguage, preferred: TranslateLanguage?) -> TranslateLanguage {
        resolvedTarget(preferred ?? defaultTarget(for: source), source: source)
    }

    /// 原文语言和目标语言相同时自动换成另一种（中文 ↔ 英文）
    static func resolvedTarget(_ target: TranslateLanguage, source: TranslateLanguage) -> TranslateLanguage {
        guard target == source else { return target }
        return source.isChinese ? .english : .simplifiedChinese
    }
}
