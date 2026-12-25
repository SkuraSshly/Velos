import AppKit
import Testing
@testable import VelosOCRKit

/// 识别出来的文字照原来的样子排：作者自己分的行留着，被窗口挤断的句子接起来
struct OriginalLinesTests {
    private static let font = NSFont.systemFont(ofSize: 14)
    private static let detector = LanguageDetector(preferredLanguages: [.simplifiedChinese, .english])

    /// 像截图里那样一行行摆好再排。indents：第几行往右缩几个字；gaps：第几行前面多空几个字高；fromRight：从右往左写，靠右排
    private func compose(_ rows: [String], indents: [Int: Double] = [:], gaps: [Int: Double] = [:], fromRight: Bool = false) -> String {
        let size = Double(Self.font.pointSize), pitch = size * 1.4
        let widths = rows.map { Double(($0 as NSString).size(withAttributes: [.font: Self.font]).width) }
        let page = CGSize(width: widths.max()! + size * 6, height: pitch * Double(rows.count + 2) + size * gaps.values.reduce(0, +))
        var y = page.height - size
        let lines = rows.indices.map { i -> OCRLine in
            y -= pitch + size * gaps[i, default: 0]
            let x = fromRight ? page.width - size - widths[i] : size + size * indents[i, default: 0]
            let box = CGRect(x: x / page.width, y: y / page.height, width: widths[i] / page.width, height: size / page.height)
            return OCRLine(id: i, text: rows[i], box: box, confidence: 1)
        }
        return LayoutComposer(imageSize: page, language: nil, detector: Self.detector).compose(lines).text
    }

    /// 在这么宽的窗口里会折成哪几行
    private func wrap(_ text: String, width: Double) -> [String] {
        let string = text as NSString, setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: Self.font]))
        var rows: [String] = [], start = 0
        while start < string.length {
            let length = max(1, CTTypesetterSuggestLineBreak(setter, start, width))
            rows.append(string.substring(with: NSRange(location: start, length: length)).trimmingCharacters(in: .whitespaces))
            start += length
        }
        return rows
    }

    // 狄金森的诗（1891 年出版，公版）
    private static let poem = ["Will there really be a morning?", "Is there such a thing as day?", "Could I see it from the mountains", "If I were as tall as they?"]

    @Test func 真实识别出来的四行诗_还是四行() {
        // README 那张翻译图里实际识别到的位置：最宽的是第三行，第二行后面差一点就放得下「Could」
        let boxes = [(15.0, 227.0, 18.0, 95.0), (13.8, 204.1, 18.8, 66.7), (15.0, 245.0, 15.0, 44.0), (14.0, 170.0, 19.0, 13.0)]
        let lines = zip(Self.poem, boxes).enumerated().map { i, line in
            OCRLine(id: i, text: line.0, box: CGRect(x: line.1.0 / 300, y: line.1.3 / 124, width: line.1.1 / 300, height: line.1.2 / 124), confidence: 1)
        }
        #expect(LayoutComposer(imageSize: CGSize(width: 300, height: 124), language: nil, detector: Self.detector).compose(lines).text == Self.poem.joined(separator: "\n"))
    }

    @Test(arguments: [
        ["Two roads diverged in a yellow wood,", "And sorry I could not travel both", "And be one traveler, long I stood", "And looked down one as far as I could", "To where it bent in the undergrowth;"],
        ["New Window", "New Tab", "Open Recent", "Close All Windows", "Page Setup…", "Print…"],
        ["General", "Appearance", "Notifications", "Privacy & Security", "Wallpaper", "Sound"],
        ["Products", "Pricing", "Documentation", "Customer Stories", "About Us", "Contact Sales"],
        ["The Old Mill", "12 River Lane", "Little Harbour", "HX4 8QT"],
        ["Sign in to your account", "Create a new account", "Continue as guest", "Forgot your password?"],
        ["Open System Settings", "Choose Privacy and Security from the list", "Click Open Anyway."],
        ["白日依山尽", "黄河入海流", "欲穷千里目", "更上一层楼"],
        ["轻轻的我走了，", "正如我轻轻的来；", "我轻轻的招手，", "作别西天的云彩。"],
        ["明月几时有？把酒问青天。", "不知天上宫阙，今夕是何年。", "我欲乘风归去，又恐琼楼玉宇，", "高处不胜寒。", "起舞弄清影，何似在人间。"],
        ["买牛奶", "给妈妈打电话", "去照相馆取照片", "浇花"],
        ["ホットコーヒー", "アイスカフェラテ", "本日のケーキセット", "抹茶アイス"],
        ["별을 노래하는 마음으로", "모든 죽어가는 것을 사랑해야지", "그리고 나한테 주어진 길을", "걸어가야겠다."],
    ])
    func 诗_菜单_清单_一行还是一行(_ rows: [String]) {
        #expect(compose(rows) == rows.joined(separator: "\n"))
    }

    @Test func 隔行缩进的诗_不会多出空行() {
        #expect(compose(Self.poem, indents: [1: 1.6, 3: 1.6]) == Self.poem.joined(separator: "\n"))
    }

    @Test func 诗的两节之间_空一行() {
        #expect(compose(Self.poem + Self.poem, gaps: [4: 1]) == [Self.poem, Self.poem].map { $0.joined(separator: "\n") }.joined(separator: "\n\n"))
    }

    @Test(arguments: [
        "The harbor is quiet in the early morning. Fishing boats leave before sunrise, and by noon the market is full of people looking for something fresh to cook for dinner.",
        "PLEASE KEEP THIS DOOR CLOSED AT ALL TIMES. IF THE ALARM SOUNDS, WALK CALMLY TO THE NEAREST EXIT AND WAIT OUTSIDE UNTIL SOMEONE TELLS YOU IT IS SAFE TO RETURN.",
        "清晨的港口很安静。渔船天不亮就出海了，到了中午，市场里挤满了想买点新鲜东西回家做饭的人，连平时冷清的小巷子也热闹起来。",
        "朝の港はとても静かです。漁船は夜明け前に出ていき、昼になると市場は新鮮な魚を探す人でいっぱいになって、いつもは静かな路地までにぎやかになります。",
        "이른 아침의 항구는 조용합니다. 고깃배는 해가 뜨기 전에 나가고, 점심때가 되면 시장은 싱싱한 생선을 찾는 사람들로 붐빕니다.",
    ], [120.0, 180, 240, 300, 380, 460])
    func 被窗口挤断的文章_接成一段(_ text: String, width: Double) {
        let rows = wrap(text, width: width)
        #expect(!compose(rows).contains("\n"), "\(rows)")
    }

    @Test(arguments: [
        ["Nora", "Are you still coming on Saturday? We moved the start to four because the hall is only free until eight.", "Sam", "Yes!", "I will bring the speakers and the long cable, but someone else has to pick up the cake."],
        ["小林", "星期六你还来吗？场地只能用到晚上八点，所以我们把开始的时间提前到了四点。", "阿树", "来！", "音箱和长的那根线我带过去，不过蛋糕得麻烦别人去取一下。"],
        ["自動アップデート", "新しいバージョンをバックグラウンドで読み込み、終了したときに入れます。", "言語", "メニューで使う言語を選びます。開き直すと切り替わります。"],
        ["Latest", "City council approves new bicycle lanes along the river", "Museum reopens after two years of repairs", "Heavy rain expected in the north this weekend", "Local bakery wins national bread prize"],
    ], [240.0, 330, 500])
    func 聊天_设置_新闻_短行照旧_折行的长句接上(_ items: [String], width: Double) {
        #expect(compose(items.flatMap { wrap($0, width: width) }) == items.joined(separator: "\n"))
    }

    @Test(arguments: ["•", "・", "• "], [200.0, 260])
    func 列表里折行的一项_接上(_ mark: String, width: Double) {
        // 中文、日文识别出来，符号后面常常没有空格
        let items = ["修复从网络文件夹打开很大的文档时会退出的问题", "搜索更快", "边栏会记住上次的宽度"].map { mark + $0 }
        let rows = items.flatMap { wrap($0, width: width) }
        let hanging = Dictionary(uniqueKeysWithValues: rows.indices.filter { !rows[$0].hasPrefix(mark) }.map { ($0, 0.8) })
        #expect(compose(rows, indents: hanging) == items.joined(separator: "\n"))
    }

    @Test func 从右往左写的文章_接成一段() {
        let text = "يأتي قط الجيران كل مساء إلى شرفتنا ويجلس هناك وقتا طويلا. لا يموء ولا يطلب الطعام، بل ينظر فقط إلى المارة في الأسفل."
        for width in [160.0, 240, 320] { #expect(compose(wrap(text, width: width), fromRight: true) == text) }
    }

    @Test func 碰巧每行都是大写开头的文章_也接得上() {
        let rows = ["In test packages where this file is renamed", "README-test, the license file is renamed", "LICENSE-test."]
        #expect(compose(rows) == rows.joined(separator: " "))
    }

    @Test(arguments: ["This command only works inside a folder that has a settings file.", "重新启动这台电脑之后新的设置才会真正生效。"])
    func 一句话折成两行_接得上(_ text: String) {
        let whole = Double((text as NSString).size(withAttributes: [.font: Self.font]).width)
        for part in [0.55, 0.65, 0.8] {
            let rows = wrap(text, width: whole * part)
            #expect(rows.count == 2 && compose(rows) == text, "\(rows)")
        }
    }

    @Test func 段落之间空出一截_就是两段() {
        // 上一段的最后一行正好写满，只有间距看得出来是两段
        let rows = ["The ferry leaves every hour from the", "north pier and takes twenty minutes.", "Tickets are sold on board, so there is", "no need to book ahead."]
        #expect(compose(rows, gaps: [2: 0.7]) == "\(rows[0]) \(rows[1])\n\n\(rows[2]) \(rows[3])")
        #expect(!compose(rows).contains("\n\n"))
    }
}
