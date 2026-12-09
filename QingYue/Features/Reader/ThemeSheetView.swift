import SwiftUI

struct ThemeSheetView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    let theme: ReaderTheme
    let onClose: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            sheetHeader(title: "护眼主题与夜间亮度", theme: theme, onClose: onClose)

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

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("深夜柔光遮罩（低于系统最低亮度护眼）")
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
