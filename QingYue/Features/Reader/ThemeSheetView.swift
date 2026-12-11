import SwiftUI
import UIKit

struct ThemeSheetView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    let theme: ReaderTheme
    let onClose: () -> Void

    @State private var screenBrightness: Double = Double(UIScreen.main.brightness)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)
    private let dimmerPresets: [(label: String, value: Double)] = [
        ("极暗", 45),
        ("夜间", 65),
        ("舒适", 85),
        ("正常", 100),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            sheetHeader(title: "护眼主题与亮度调节", theme: theme, onClose: onClose)

            VStack(alignment: .leading, spacing: 10) {
                Text("阅读主题")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.mutedColor)

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ReaderTheme.all, id: \.id) { item in
                        let selected = settingsStore.settings.themeID == item.id && !settingsStore.settings.followSystemDark
                        Button {
                            settingsStore.update {
                                $0.themeID = item.id
                                $0.followSystemDark = false
                            }
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: item.dotHex))
                                    .frame(width: 38, height: 38)
                                    .overlay(
                                        Circle()
                                            .stroke(selected ? theme.accentColor : theme.borderColor, lineWidth: selected ? 2.5 : 1.5)
                                    )
                                    .shadow(color: selected ? theme.accentColor.opacity(0.35) : .clear, radius: 4)
                                Text(item.name)
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? theme.accentColor : theme.mutedColor)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 系统屏幕亮度直调（免下拉控制中心）
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("系统屏幕亮度")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.mutedColor)
                    Spacer()
                    Text("\(Int((screenBrightness * 100).rounded()))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.titleColor)
                }
                HStack(spacing: 10) {
                    Image(systemName: "sun.min")
                        .font(.caption)
                        .foregroundStyle(theme.mutedColor)
                    Slider(
                        value: Binding(
                            get: { screenBrightness },
                            set: { val in
                                screenBrightness = val
                                UIScreen.main.brightness = CGFloat(val)
                            }
                        ),
                        in: 0.05...1.0
                    )
                    .tint(theme.accentColor)
                    Image(systemName: "sun.max.fill")
                        .font(.caption)
                        .foregroundStyle(theme.mutedColor)
                }
            }

            // 深夜柔光遮罩 + 快捷档位
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("深夜柔光遮罩（分页模式可沿左边缘上下滑调节）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.mutedColor)
                    Spacer()
                    Text("\(Int(settingsStore.settings.brightness.rounded()))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.titleColor)
                }
                Slider(
                    value: Binding(
                        get: { settingsStore.settings.brightness },
                        set: { val in settingsStore.update { $0.brightness = val } }
                    ),
                    in: 35...100,
                    step: 1
                )
                .tint(theme.accentColor)

                HStack(spacing: 8) {
                    ForEach(dimmerPresets, id: \.label) { preset in
                        let active = abs(settingsStore.settings.brightness - preset.value) < 3
                        Button {
                            settingsStore.update { $0.brightness = preset.value }
                        } label: {
                            Text("\(preset.label) \(Int(preset.value))%")
                                .font(.caption2.weight(active ? .semibold : .medium))
                                .foregroundStyle(active ? theme.accentColor : theme.mutedColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    active ? theme.accentSoftColor : theme.cardColor,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { settingsStore.settings.followSystemDark },
                set: { val in settingsStore.update { $0.followSystemDark = val } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("跟随 iOS 系统深色模式")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.titleColor)
                    Text("系统开启夜间模式时自动切换暗夜/OLED 纯黑")
                        .font(.caption2)
                        .foregroundStyle(theme.mutedColor)
                }
            }
            .tint(theme.accentColor)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 18)
        .onAppear {
            screenBrightness = Double(UIScreen.main.brightness)
        }
    }
}

func sheetHeader(title: String, theme: ReaderTheme, onClose: @escaping () -> Void) -> some View {
    VStack(spacing: 10) {
        Capsule()
            .fill(theme.dividerColor)
            .frame(width: 38, height: 4)
        HStack {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(theme.titleColor)
            Spacer()
            Button("完成", action: onClose)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.mutedColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}
