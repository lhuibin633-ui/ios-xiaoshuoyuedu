import AVFoundation
import SwiftUI

struct AutoReadTTSSheetView: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var speechManager: SpeechManager
    let theme: ReaderTheme
    let onClose: () -> Void

    @State private var voices: [AVSpeechSynthesisVoice] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            sheetHeader(title: "自动滚屏与后台锁屏听书", theme: theme, onClose: onClose)

            // 自动无缝滚屏
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动无缝滚屏")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.titleColor)
                        Text(settingsStore.settings.pageMode == .paged ? "开启时自动切换为上下滚屏模式" : "120Hz 平滑滚动，章末自动衔接下一章")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                    Spacer()
                    Button(viewModel.isAutoScrolling ? "暂停滚屏" : "开始滚屏") {
                        viewModel.toggleAutoScroll()
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.accentColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(theme.accentSoftColor, in: Capsule())
                }

                HStack {
                    Text("滚屏速度")
                        .font(.caption)
                        .foregroundStyle(theme.mutedColor)
                    Spacer()
                    Text("\(Int(settingsStore.settings.autoScrollSpeed)) pt/s")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.titleColor)
                }
                Slider(
                    value: Binding(
                        get: { settingsStore.settings.autoScrollSpeed },
                        set: { val in settingsStore.update { $0.autoScrollSpeed = val } }
                    ),
                    in: 15...140,
                    step: 5
                )
                .tint(theme.accentColor)
            }

            Divider().overlay(theme.borderColor)

            // 原生后台语音听书
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("语音听书（支持后台锁屏连播）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.titleColor)
                        Text("按当前「\(settingsStore.settings.convertMode.shortLabel)」文本朗读，锁屏可切章")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                    Spacer()
                    if speechManager.isActive {
                        HStack(spacing: 6) {
                            Button(speechManager.isPlaying ? "暂停" : "继续") {
                                speechManager.togglePlayPause()
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(theme.accentColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(theme.accentSoftColor, in: Capsule())

                            Button("停止") {
                                viewModel.stopTTS()
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(theme.cardColor, in: Capsule())
                        }
                    } else {
                        Button("开始听书") {
                            let startBlk = max(0, viewModel.ttsHighlightBlockIndex)
                            viewModel.startTTS(fromBlockIndex: startBlk)
                            viewModel.dismissHUDAndPanels()
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(theme.accentColor, in: Capsule())
                    }
                }

                HStack {
                    Text("朗读语速")
                        .font(.caption)
                        .foregroundStyle(theme.mutedColor)
                    Spacer()
                    Text(String(format: "%.2fx", settingsStore.settings.ttsRate))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.titleColor)
                }
                Slider(
                    value: Binding(
                        get: { settingsStore.settings.ttsRate },
                        set: { val in
                            let rounded = (val * 20).rounded() / 20
                            settingsStore.update { $0.ttsRate = rounded }
                            speechManager.setRate(rounded)
                        }
                    ),
                    in: 0.70...2.00,
                    step: 0.05
                )
                .tint(theme.accentColor)

                if !voices.isEmpty {
                    HStack {
                        Text("中文音色")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                        Spacer()
                        Picker("中文音色", selection: Binding(
                            get: { settingsStore.settings.ttsVoiceIdentifier },
                            set: { id in
                                settingsStore.update { $0.ttsVoiceIdentifier = id }
                                speechManager.setVoice(identifier: id)
                            }
                        )) {
                            Text("自动优选普通话").tag("")
                            ForEach(voices, id: \.identifier) { voice in
                                Text(voiceLabel(voice)).tag(voice.identifier)
                            }
                        }
                        .tint(theme.accentColor)
                    }
                    Text("提示：可在 iPhone 设置 → 辅助功能 → 朗读内容 → 声音 中下载 Siri/增强型中文语音。")
                        .font(.caption2)
                        .foregroundStyle(theme.mutedColor)
                }
            }

            Divider().overlay(theme.borderColor)

            // 睡眠定时关闭
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("定时关闭（同时停止听书与自动滚屏）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.titleColor)
                    Spacer()
                    if let badge = viewModel.sleepTimerBadgeText {
                        Text(badge)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(theme.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.accentSoftColor, in: Capsule())
                    }
                }

                HStack(spacing: 6) {
                    ForEach(SleepTimerOption.presets) { option in
                        let selected = viewModel.sleepTimerOption == option
                        Button {
                            viewModel.setSleepTimer(option)
                        } label: {
                            Text(option.label)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? theme.accentColor : theme.mutedColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? theme.accentSoftColor : theme.cardColor,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 18)
        .onAppear {
            voices = SpeechManager.availableChineseVoices()
        }
    }

    private func voiceLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        let qualityTag: String
        switch voice.quality {
        case .premium: qualityTag = " · 旗舰"
        case .enhanced: qualityTag = " · 增强"
        default: qualityTag = ""
        }
        return "\(voice.name) (\(voice.language))\(qualityTag)"
    }
}
