import Foundation

/// 判断一栏文字的行是不是作者自己分好的（诗、歌词、菜单、清单……）：是就一行一行照原样留着，不接成段落。
///
/// 图片里没有换行符，只能看样子。被窗口挤下来的文章，一行行都写到头，下一行接着说没说完的话；
/// 作者自己分的行，后面常常还空着，每行又都从头说起。
enum LineKeeper {
    static func keepsLines(_ block: TextBlock) -> Bool {
        guard block.lines.count > 1 else { return false }
        if startsAnewOnEveryLine(block) { return true }
        // 菜单、清单、五言七言：很窄又没有标点，下一个词本来就常常放不下，数换行没有意义
        let isNarrow = block.lines.allSatisfy(isNarrow)
        if isNarrow, !block.lines.contains(where: { hasSentencePunctuation($0.text) }) { return hasShortLines(block) }

        let (full, early) = countBreaks(block)
        if full > (isNarrow ? early * 2 : early) { return false }   // 很窄的，要多一倍的证据才算折行
        return early > full || hasShortLines(block)
    }

    /// 照原样留着的一栏里，这一处却是一句话被窗口挤成了两行：写到头才换行，下一行又接着说。start 是这句话开始的那行
    static func isCutOff(_ line: OCRLine, _ next: OCRLine, start: OCRLine, in block: TextBlock) -> Bool {
        guard !block.hasRoom(after: line, for: next), !TextTraits.startsWithListMarker(next.text) else { return false }
        if TextTraits.startsWithListMarker(start.text) { return true }   // 每一项都带符号，不带的就是上一项还没说完
        // 有大小写的文字看开头：小写就是接着说，大写就是另起一行
        if !block.isEastAsian, let initial = next.text.first(where: \.isLetter), initial.isCased {
            return initial.isLowercase && start.text.first(where: \.isLetter)?.isLowercase != true
        }
        // 别的文字看是不是行行写到头，直到一句话说完。短的不算；停在逗号上的要更长才算，诗句也常停在逗号上
        func runsOn(_ line: OCRLine, _ next: OCRLine) -> Bool {
            let isLong = line.text.count > (line.text.last.map("，、,".contains) == true ? 18 : 10)
            guard isLong, !TextTraits.endsSentence(line.text), !block.hasRoom(after: line, for: next) else { return false }
            // 韩文一个词里也能换行，放不下一整个词不等于写到头，还要看行尾齐不齐
            return block.language != .korean || block.rightmost.map { block.isAligned(line, $0, edge: .right) } == true
        }
        guard runsOn(line, next) else { return false }
        let rest = block.lines.drop { $0 != next }
        let end = zip(rest, rest.dropFirst()).first { !runsOn($0, $1) }?.0 ?? rest.last
        return end.map { TextTraits.endsSentence($0.text) } == true
    }

    /// 每一行都以大写开头，而且不会是碰巧
    private static func startsAnewOnEveryLine(_ block: TextBlock) -> Bool {
        let lines = block.lines
        guard lines.count > 2 else { return false }
        var words = 0, capitals = 0
        for line in lines {
            let initials = line.text.split(separator: " ").compactMap { $0.first(where: \.isLetter) }
            guard initials.first?.isUppercase == true else { return false }
            words += initials.count - 1
            capitals += initials.dropFirst().filter(\.isUppercase).count
        }
        let capitalRatio = Double(capitals + 1) / Double(words + 2)

        // 假如是折行的文章，每处换行碰巧都这样的可能性
        var chance = 1.0
        for (line, next) in zip(lines, lines.dropFirst()) {
            let isUnfinished = !TextTraits.endsSentence(line.text) || line.text.hasSuffix("…") || line.text.hasSuffix("...")
            if isUnfinished, block.hasRoom(after: line, for: next) {
                chance *= 0.1   // 话没说完、后面又还空着就换行：几乎不会
            } else if TextTraits.startsCapitalized(next.text) {
                chance *= capitalRatio   // 看行中间的大写有多常见；「README」这种本来就大写的不能当证据
            }
        }
        return chance < 0.03
    }

    /// 有几处是写到头才换行的（被窗口挤的），几处没写到头就换行（作者自己换的）；看不准的不算
    private static func countBreaks(_ block: TextBlock) -> (full: Int, early: Int) {
        let lines = block.lines
        var full = 0, early = 0
        for (line, next) in zip(lines, lines.dropFirst()) {
            let stops = line.text.last?.isPunctuation == true
            let goesOn = TextTraits.startsLowercase(next.text) || (lines.count == 2 && !stops && TextTraits.endsSentence(next.text))
            if stops, !goesOn { continue }   // 停在标点上，看不出来
            // 最宽的一行总是「写到头」的；大写开头多半是另起一行（德语的名词都大写，不算）：都不能当证据
            let isUnclear = line == block.rightmost || (TextTraits.startsCapitalized(next.text) && block.language != .german)
            let room = block.room(after: line, for: next)
            if room > 0.5 { early += 1 } else if room < 0.1, goesOn || !isUnclear { full += 1 }
        }
        return (full, early)
    }

    /// 一行只有十个字以内，或者四个词以内、又不是接着上一行说的
    private static func isNarrow(_ line: OCRLine) -> Bool {
        line.text.count <= 10 || (!TextTraits.startsLowercase(line.text) && TextTraits.wordCount(line.text) <= 4)
    }

    /// 省略号不算：菜单里常有「打印…」
    private static func hasSentencePunctuation(_ text: String) -> Bool {
        text.replacingOccurrences(of: "...", with: "").contains(where: "，。！？；：、,.!?;:".contains)
    }

    /// 每行都短；行尾都停在标点上，或者几乎没有标点的，可以稍长一点
    private static func hasShortLines(_ block: TextBlock) -> Bool {
        var words = 0, characters = 0, punctuation = 0, punctuatedEnds = 0
        for line in block.lines {
            if hasSentenceBreakInMiddle(line.text) { return false }
            let marks = TextTraits.punctuationCount(line.text, excluding: symbols)
            words += TextTraits.wordCount(line.text)
            characters += line.text.filter { !$0.isWhitespace }.count - marks
            punctuation += marks
            if let last = line.text.last, last.isPunctuation, !symbols.contains(last) { punctuatedEnds += 1 }
        }
        let count = Double(block.lines.count), punctuationPerLine = Double(punctuation) / count
        let stopsEveryLine = Double(punctuatedEnds) / count >= 0.8
        guard Double(characters) / count >= 2, punctuationPerLine <= (stopsEveryLine ? 2 : 1.5) else { return false }
        let scale = stopsEveryLine || punctuationPerLine <= 0.1 ? 1.5 : 1
        return block.isEastAsian ? Double(characters) / count <= 12 * scale : Double(words) / count <= 7 * scale
    }

    /// 不算作标点的符号
    private static let symbols = "《》一•·・-#—"

    /// 一句话说完，同一行里又起一句：是文章
    private static func hasSentenceBreakInMiddle(_ text: String) -> Bool {
        let characters = Array(text)
        for (index, character) in characters.enumerated() where TextTraits.isSentenceEnder(character) {
            if let letter = characters[(index + 1)...].first(where: \.isLetter), letter.isUppercase { return true }
        }
        return false
    }
}
