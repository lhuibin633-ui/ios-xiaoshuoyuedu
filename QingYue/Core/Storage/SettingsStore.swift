import Combine
import Foundation

/// 基于 UserDefaults 的响应式阅读器设置仓库
@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    private let storageKey = "com.qingyue.readerSettings.v1"
    private let defaults: UserDefaults

    @Published public var settings: ReaderSettings {
        didSet {
            if settings != oldValue {
                persist()
            }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(ReaderSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = ReaderSettings()
        }
    }

    public func update(_ transform: (inout ReaderSettings) -> Void) {
        var copy = settings
        transform(&copy)
        settings = copy
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: storageKey)
        }
    }

    /// 便捷繁转简方法（按当前设置）
    public func convert(_ text: String) -> String {
        ChineseConverter.shared.convert(
            text,
            mode: settings.convertMode,
            convertQuotes: settings.convertQuotes
        )
    }
}
