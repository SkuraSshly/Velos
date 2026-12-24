import Foundation

/// 这个进程是谁、该读写哪份设置
enum AppIdentity {
    private static let settingsSuffix = ".settings"

    /// 这个进程是 VelosSettings（标识是 Velos 的标识加 .settings）
    static let isSettingsApp = Bundle.main.bundleIdentifier?.hasSuffix(settingsSuffix) == true

    /// Velos 的标识（在 VelosSettings 里去掉 .settings）
    static let mainBundleID: String = {
        let id = Bundle.main.bundleIdentifier ?? "local.velos.Velos"
        return isSettingsApp ? String(id.dropLast(settingsSuffix.count)) : id
    }()

    /// VelosSettings 的标识
    static var settingsBundleID: String { mainBundleID + settingsSuffix }

    /// Velos 的设置文件。VelosSettings 读写的也是这一份（不是它自己的）
    nonisolated(unsafe) static let defaults: UserDefaults = {
        #if DEBUG
        if selfTestDirectory != nil, let test = UserDefaults(suiteName: selfTestID) {
            test.setPersistentDomain(UserDefaults.standard.persistentDomain(forName: mainBundleID) ?? [:], forName: selfTestID)
            return test
        }
        #endif
        return isSettingsApp ? (UserDefaults(suiteName: mainBundleID) ?? .standard) : .standard
    }()

    #if DEBUG
    /// 正在跑界面自测（VELOS_UITEST 这类环境变量）时的输出目录，平时是 nil。
    /// 自测会关掉晾衣绳、清空截图、改 Key，所以设置、绳子上的截图、钥匙串条目都用自己的一份（设置从用户的抄来）：
    /// 中途被停掉，用户的东西也原样不动
    static let selfTestDirectory: URL? = {
        let environment = ProcessInfo.processInfo.environment
        let path = ["UITEST", "RECTEST", "FEATURETEST", "SPLITTEST", "SOUNDTEST", "SHOWCASE", "SETTINGS_SHOTS",
                    "SNAPSHOT_DIR", "MEMORY_PROBE", "MEMORY_SHOT"].compactMap { environment["VELOS_" + $0] }.first
        if let path { return URL(fileURLWithPath: path, isDirectory: true) }
        // VELOS_SELFTEST 的值是次数，不是目录
        return environment["VELOS_SELFTEST"] == nil ? nil : FileManager.default.temporaryDirectory.appendingPathComponent("VelosSelfTest")
    }()

    /// 自测用的设置文件、钥匙串条目的名字
    static let selfTestID = "local.velos.selftest"
    #endif
}
