import SwiftUI

struct ReaderHUDOverlay: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    let theme: ReaderTheme
    let onExit: () -> Void
    let onOpenSource: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 顶部控制栏
            HStack(spacing: 8) {
                Button(action: onExit) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                        Text("退出")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(theme.titleColor)
                    .padding(.horizontal, 8)
                    .frame(height: 34)
                }

                VStack(spacing: 1) {
                    Text(viewModel.displayChapterTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.titleColor)
                        .lineLimit(1)
                    Text(viewModel.displayBookTitle)
                        .font(.caption2)
                        .foregroundStyle(theme.mutedColor)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)

                Button {
                    viewModel.cycleConvertMode()
                } label: {
                    Text(settingsStore.settings.convertMode.shortLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentColor)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(theme.accentSoftColor, in: Capsule())
                }
                .accessibilityLabel("切换繁简模式")

                Button(action: onOpenSource) {
                    Text("原页")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.titleColor)
                        .padding(.horizontal, 6)
                        .frame(height: 34)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(theme.surfaceColor.opacity(0.95).ignoresSafeArea(edges: .top))
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.borderColor).frame(height: 0.5)
            }
            .offset(y: viewModel.isHUDOpen ? 0 : -140)
            .opacity(viewModel.isHUDOpen ? 1 : 0)
            .allowsHitTesting(viewModel.isHUDOpen)

            Spacer()

            // 底部控制栏
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        Task { await viewModel.goPrevChapter() }
                    } label: {
                        Text("上一章")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .disabled(viewModel.activeChapter?.prevURL.isEmpty ?? true)
                    .opacity((viewModel.activeChapter?.prevURL.isEmpty ?? true) ? 0.35 : 1)

                    Text(viewModel.hudProgressLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.mutedColor)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)

                    Button {
                        Task { await viewModel.goNextChapter() }
                    } label: {
                        Text("下一章")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .disabled(viewModel.activeChapter?.nextURL.isEmpty ?? true)
                    .opacity((viewModel.activeChapter?.nextURL.isEmpty ?? true) ? 0.35 : 1)
                }
                .padding(.bottom, 6)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.borderColor).frame(height: 0.5)
                }

                HStack(spacing: 0) {
                    dockButton(title: "目录", icon: "list.bullet", panel: .toc)
                    dockButton(title: "缓存", icon: "arrow.down.circle", panel: .cache)
                    dockButton(title: "听书/滚屏", icon: "headphones", panel: .autoTTS)
                    dockButton(title: "外观", icon: "sun.max", panel: .theme)
                    dockButton(title: "设置", icon: "slider.horizontal.3", panel: .settings)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 10)
            .background(theme.surfaceColor.opacity(0.95).ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) {
                Rectangle().fill(theme.borderColor).frame(height: 0.5)
            }
            .offset(y: viewModel.isHUDOpen ? 0 : 180)
            .opacity(viewModel.isHUDOpen ? 1 : 0)
            .allowsHitTesting(viewModel.isHUDOpen)
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.90), value: viewModel.isHUDOpen)
    }

    private func dockButton(title: String, icon: String, panel: ReaderPanel) -> some View {
        let active = viewModel.activePanel == panel
        return Button {
            viewModel.openPanel(panel)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
            }
            .foregroundStyle(active ? theme.accentColor : theme.titleColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
    }
}
