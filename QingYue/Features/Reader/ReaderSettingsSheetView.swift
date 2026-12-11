import SwiftUI
import UIKit

struct ReaderSettingsSheetView: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    let theme: ReaderTheme
    let onClose: () -> Void

    @State private var filtersDraft: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sheetHeader(title: "阅读与繁转简设置", theme: theme, onClose: onClose)

                // 繁转简模式
                VStack(alignment: .leading, spacing: 8) {
                    Text("自动繁体转简体策略（离线 OpenCC 词库）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.mutedColor)
                    segmentedRow(items: ConvertMode.allCases, selected: settingsStore.settings.convertMode, label: \.fullLabel) { mode in
                        settingsStore.update { $0.convertMode = mode }
                        viewModel.bumpContentRevision()
                    }
                }

                Toggle(isOn: Binding(
                    get: { settingsStore.settings.convertQuotes },
                    set: { val in
                        settingsStore.update { $0.convertQuotes = val }
                        viewModel.bumpContentRevision()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("港台引号转大陆引号")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                        Text("将「」『』自动转为“”‘’")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                }
                .tint(theme.accentColor)

                Divider().overlay(theme.borderColor)

                // 翻页方式与手感
                VStack(alignment: .leading, spacing: 8) {
                    Text("翻页方式（夸克双模式）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.mutedColor)
                    segmentedRow(items: PageMode.allCases, selected: settingsStore.settings.pageMode, label: \.label) { mode in
                        viewModel.switchPageMode(to: mode)
                    }
                }

                if settingsStore.settings.pageMode == .paged {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("翻页动效（仿真卷页 / 平滑 / 瞬切）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.mutedColor)
                        segmentedRow(items: PageTurnStyle.allCases, selected: settingsStore.settings.pageTurnStyle, label: \.label) { style in
                            settingsStore.update { $0.pageTurnStyle = style }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("单手点击热区（单手模式点左侧也可下翻）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.mutedColor)
                        segmentedRow(items: TapZoneLayout.allCases, selected: settingsStore.settings.tapZoneLayout, label: \.label) { layout in
                            settingsStore.update { $0.tapZoneLayout = layout }
                        }
                    }
                }

                Toggle(isOn: Binding(
                    get: { settingsStore.settings.hapticFeedback },
                    set: { val in settingsStore.update { $0.hapticFeedback = val } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("翻页与交互震动触感")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                        Text("翻页轻触感、跨章与长按段落微震动反馈")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                }
                .tint(theme.accentColor)

                Toggle(isOn: Binding(
                    get: { settingsStore.settings.volumeKeyPaging },
                    set: { val in
                        settingsStore.update { $0.volumeKeyPaging = val }
                        viewModel.updateVolumeKeyActivation()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("实体音量键翻页（左右分页模式）")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                        Text("音量+ 上一页，音量- 下一页；听书时自动暂停拦截")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                }
                .tint(theme.accentColor)

                Divider().overlay(theme.borderColor)

                // 字体选择与排版精调
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("iPhone 原生中文字体")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.mutedColor)
                        Spacer()
                        Button("恢复默认排版") {
                            viewModel.resetTypographyDefaults()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accentColor)
                    }
                    segmentedRow(items: ReaderFontFamily.allCases, selected: settingsStore.settings.fontFamily, label: \.displayName) { font in
                        settingsStore.update { $0.fontFamily = font }
                    }
                }

                Toggle("正文适当加粗（暗色/OLED 屏幕更清晰）", isOn: Binding(
                    get: { settingsStore.settings.fontBold },
                    set: { val in settingsStore.update { $0.fontBold = val } }
                ))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.titleColor)
                .tint(theme.accentColor)

                stepperRow(
                    title: "字号大小",
                    valueText: "\(Int(settingsStore.settings.fontSize))",
                    decLabel: "A-",
                    incLabel: "A+",
                    onDec: { settingsStore.update { $0.fontSize = max(14, $0.fontSize - 1) } },
                    onInc: { settingsStore.update { $0.fontSize = min(30, $0.fontSize + 1) } }
                )

                stepperRow(
                    title: "字间距",
                    valueText: String(format: "%.1f", settingsStore.settings.letterSpacing),
                    decLabel: "紧",
                    incLabel: "宽",
                    onDec: { settingsStore.update { $0.letterSpacing = max(0.0, (($0.letterSpacing - 0.2) * 10).rounded() / 10) } },
                    onInc: { settingsStore.update { $0.letterSpacing = min(2.4, (($0.letterSpacing + 0.2) * 10).rounded() / 10) } }
                )

                stepperRow(
                    title: "行间距",
                    valueText: String(format: "%.2f", settingsStore.settings.lineHeight),
                    decLabel: "－",
                    incLabel: "＋",
                    onDec: { settingsStore.update { $0.lineHeight = max(1.35, (($0.lineHeight - 0.1) * 100).rounded() / 100) } },
                    onInc: { settingsStore.update { $0.lineHeight = min(2.45, (($0.lineHeight + 0.1) * 100).rounded() / 100) } }
                )

                stepperRow(
                    title: "段落间距",
                    valueText: String(format: "%.2fem", settingsStore.settings.paragraphSpacing),
                    decLabel: "紧",
                    incLabel: "松",
                    onDec: { settingsStore.update { $0.paragraphSpacing = max(0.35, (($0.paragraphSpacing - 0.1) * 100).rounded() / 100) } },
                    onInc: { settingsStore.update { $0.paragraphSpacing = min(1.80, (($0.paragraphSpacing + 0.1) * 100).rounded() / 100) } }
                )

                stepperRow(
                    title: "左右边距",
                    valueText: "\(Int(settingsStore.settings.paddingX))",
                    decLabel: "窄",
                    incLabel: "宽",
                    onDec: { settingsStore.update { $0.paddingX = max(10, $0.paddingX - 4) } },
                    onInc: { settingsStore.update { $0.paddingX = min(44, $0.paddingX + 4) } }
                )

                Toggle("段落首行缩进两字符", isOn: Binding(
                    get: { settingsStore.settings.textIndent },
                    set: { val in settingsStore.update { $0.textIndent = val } }
                ))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.titleColor)
                .tint(theme.accentColor)

                Toggle("后台礼貌预加载下 1 章", isOn: Binding(
                    get: { settingsStore.settings.autoPreload },
                    set: { val in settingsStore.update { $0.autoPreload = val } }
                ))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.titleColor)
                .tint(theme.accentColor)

                Toggle("顶部显示当前章节名与电量", isOn: Binding(
                    get: { settingsStore.settings.showStatusBar },
                    set: { val in settingsStore.update { $0.showStatusBar = val } }
                ))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.titleColor)
                .tint(theme.accentColor)

                Toggle("阅读与自动滚屏时保持屏幕常亮", isOn: Binding(
                    get: { settingsStore.settings.keepScreenOn },
                    set: { val in settingsStore.update { $0.keepScreenOn = val } }
                ))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.titleColor)
                .tint(theme.accentColor)

                Divider().overlay(theme.borderColor)

                if let host = viewModel.activeChapter?.host, !host.isEmpty {
                    Toggle(isOn: Binding(
                        get: { viewModel.isCurrentHostAutoEnter },
                        set: { _ in Task { await viewModel.toggleHostAutoEnter() } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("记住本站自动进入小说模式")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.titleColor)
                            Text("下次打开 \(host) 章节页直接进入")
                                .font(.caption2)
                                .foregroundStyle(theme.mutedColor)
                        }
                    }
                    .tint(theme.accentColor)
                }

                Toggle(isOn: Binding(
                    get: { settingsStore.settings.autoEnterGlobal },
                    set: { val in settingsStore.update { $0.autoEnterGlobal = val } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全站智能检测自动进入")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                        Text("任意网页识别到小说正文时自动切换阅读器")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                }
                .tint(theme.accentColor)

                Divider().overlay(theme.borderColor)

                // 自定义净化屏蔽词与正则表达式
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("自定义净化词/正则（每行一条，支持 /正则/）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.mutedColor)
                        Spacer()
                        Button("保存规则") {
                            Task { await viewModel.applyCustomFilters(filtersDraft) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.accentSoftColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    TextEditor(text: $filtersDraft)
                        .font(.footnote)
                        .foregroundStyle(theme.titleColor)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 82)
                        .padding(8)
                        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(theme.borderColor, lineWidth: 0.8)
                        )
                    Text("示例：本章由某某站整理   或   /PS[:：].*求月票/i")
                        .font(.caption2)
                        .foregroundStyle(theme.mutedColor)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 22)
        }
        .frame(maxHeight: UIScreen.main.bounds.height * 0.72)
        .onAppear {
            filtersDraft = settingsStore.settings.customFilters.joined(separator: "\n")
        }
    }

    private func segmentedRow<T: Identifiable & Equatable>(
        items: [T],
        selected: T,
        label: KeyPath<T, String>,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                let active = item == selected
                Button {
                    onSelect(item)
                } label: {
                    Text(item[keyPath: label])
                        .font(.footnote.weight(active ? .semibold : .medium))
                        .foregroundStyle(active ? theme.accentColor : theme.mutedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            active ? theme.surfaceColor : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 4, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func stepperRow(
        title: String,
        valueText: String,
        decLabel: String,
        incLabel: String,
        onDec: @escaping () -> Void,
        onInc: @escaping () -> Void
    ) -> some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.titleColor)
            Spacer()
            HStack(spacing: 10) {
                Button(action: onDec) {
                    Text(decLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.titleColor)
                        .frame(width: 44, height: 34)
                        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                Text(valueText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(theme.titleColor)
                    .frame(minWidth: 50)
                Button(action: onInc) {
                    Text(incLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.titleColor)
                        .frame(width: 44, height: 34)
                        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }
}
