import SwiftUI

struct ReaderHUDOverlay: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    let theme: ReaderTheme
    let onExit: () -> Void
    let onOpenSource: () -> Void

    @State private var isDraggingSlider = false
    @State private var sliderValue: Double = 0

    private var usesTocSlider: Bool {
        viewModel.tocItems.count > 1
    }

    private var usesPageSlider: Bool {
        !usesTocSlider && settingsStore.settings.pageMode == .paged && viewModel.pagedPageCount > 1
    }

    private var sliderMaxValue: Double {
        if usesTocSlider {
            return Double(max(1, viewModel.tocItems.count - 1))
        }
        if usesPageSlider {
            return Double(max(1, viewModel.pagedPageCount - 1))
        }
        return 1
    }

    private var currentSyncedSliderValue: Double {
        if usesTocSlider {
            return Double(viewModel.activeTocIndex ?? 0)
        }
        if usesPageSlider {
            return Double(viewModel.pagedPageIndex)
        }
        return 0
    }

    private var progressCaption: String {
        if isDraggingSlider {
            let targetIdx = Int(sliderValue.rounded())
            if usesTocSlider, targetIdx >= 0, targetIdx < viewModel.tocItems.count {
                return "松手跳转 · 第 \(targetIdx + 1)/\(viewModel.tocItems.count) 章：\(viewModel.tr(viewModel.tocItems[targetIdx].title))"
            }
            if usesPageSlider {
                return "松手跳转 · 第 \(targetIdx + 1) / \(viewModel.pagedPageCount) 页"
            }
        }
        return viewModel.hudProgressLabel
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部控制栏
            HStack(spacing: 6) {
                Button(action: onExit) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                        Text("退出")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(theme.titleColor)
                    .padding(.horizontal, 6)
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
                    viewModel.openPanel(.aiProofread)
                } label: {
                    Group {
                        if viewModel.isAIProofreading {
                            ProgressView()
                                .tint(theme.accentColor)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(viewModel.activeChapterQuality.hasIssues ? theme.accentColor : theme.titleColor)
                        }
                    }
                    .frame(width: 28, height: 34)
                }
                .accessibilityLabel("AI 乱码精校与编码")

                Button {
                    Task { await viewModel.refreshCurrentChapter() }
                } label: {
                    Group {
                        if viewModel.isRefreshingChapter {
                            ProgressView()
                                .tint(theme.accentColor)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.titleColor)
                        }
                    }
                    .frame(width: 30, height: 34)
                }
                .disabled(viewModel.isRefreshingChapter)
                .accessibilityLabel("重新抓取当前章")

                Button {
                    viewModel.cycleConvertMode()
                } label: {
                    Text(settingsStore.settings.convertMode.shortLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentColor)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(theme.accentSoftColor, in: Capsule())
                }
                .accessibilityLabel("切换繁简模式")

                Button(action: onOpenSource) {
                    Text("原页")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.titleColor)
                        .padding(.horizontal, 5)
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
                VStack(spacing: 6) {
                    Text(progressCaption)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(isDraggingSlider ? theme.accentColor : theme.mutedColor)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)

                    HStack(spacing: 10) {
                        Button {
                            Task { await viewModel.goPrevChapter() }
                        } label: {
                            Text("上一章")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(theme.titleColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .disabled(!viewModel.hasPrevChapterForActive)
                        .opacity(viewModel.hasPrevChapterForActive ? 1 : 0.35)

                        if usesTocSlider || usesPageSlider {
                            Slider(
                                value: Binding(
                                    get: { isDraggingSlider ? sliderValue : currentSyncedSliderValue },
                                    set: { sliderValue = $0 }
                                ),
                                in: 0...sliderMaxValue,
                                step: 1,
                                onEditingChanged: { editing in
                                    if editing {
                                        sliderValue = currentSyncedSliderValue
                                        isDraggingSlider = true
                                    } else {
                                        isDraggingSlider = false
                                        let target = Int(sliderValue.rounded())
                                        if usesTocSlider {
                                            Task { await viewModel.jumpToTocIndex(target) }
                                        } else if usesPageSlider {
                                            viewModel.jumpToPageIndex(target)
                                        }
                                    }
                                }
                            )
                            .tint(theme.accentColor)
                        } else {
                            Spacer()
                        }

                        Button {
                            Task { await viewModel.goNextChapter() }
                        } label: {
                            Text("下一章")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(theme.titleColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .disabled(!viewModel.hasNextChapterForActive)
                        .opacity(viewModel.hasNextChapterForActive ? 1 : 0.35)
                    }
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
            .offset(y: viewModel.isHUDOpen ? 0 : 210)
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
