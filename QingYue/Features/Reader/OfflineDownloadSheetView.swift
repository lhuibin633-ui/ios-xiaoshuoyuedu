import SwiftUI

struct OfflineDownloadSheetView: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject private var cacheService: OfflineCacheService
    let theme: ReaderTheme
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            sheetHeader(title: "离线缓存（地铁 / 飞行模式阅读）", theme: theme, onClose: onClose)

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.displayBookTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.titleColor)
                        .lineLimit(1)
                    Text("本地已缓存 \(viewModel.bookCachedCount) 章（自动保留原文，离线仍可随时切换大陆简/纯简/原繁）")
                        .font(.caption2)
                        .foregroundStyle(theme.mutedColor)
                }
                Spacer()
            }
            .padding(12)
            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let prog = cacheService.progress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(prog.isRunning ? "正在缓存：\(prog.currentTitle)" : "缓存任务已结束")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.titleColor)
                            .lineLimit(1)
                        Spacer()
                        Text("\(prog.completed)/\(prog.total)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.accentColor)
                    }
                    ProgressView(value: prog.fraction)
                        .tint(theme.accentColor)
                    HStack {
                        if prog.failed > 0 {
                            Text("失败 \(prog.failed) 章")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        } else if prog.skippedCached > 0 {
                            Text("跳过已缓存 \(prog.skippedCached) 章")
                                .font(.caption2)
                                .foregroundStyle(theme.mutedColor)
                        }
                        Spacer()
                        if prog.isRunning {
                            Button("取消下载") {
                                cacheService.cancelBatchDownload()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        }
                    }
                }
                .padding(12)
                .background(theme.accentSoftColor.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                cacheActionButton(title: "缓存后续 20 章", subtitle: "约 15 秒") {
                    viewModel.startBatchCache(count: 20)
                }
                cacheActionButton(title: "缓存后续 50 章", subtitle: "通勤推荐") {
                    viewModel.startBatchCache(count: 50)
                }
                cacheActionButton(title: "缓存后续 100 章", subtitle: "长途离线") {
                    viewModel.startBatchCache(count: 100)
                }
                cacheActionButton(title: "缓存后面全部", subtitle: "整本未读章节") {
                    viewModel.startBatchCache(count: OfflineCacheService.cacheAllCount)
                }
            }
            .disabled(cacheService.progress?.isRunning == true)
            .opacity(cacheService.progress?.isRunning == true ? 0.55 : 1)

            if viewModel.bookCachedCount > 0 {
                Button(role: .destructive) {
                    Task { await viewModel.clearCurrentBookCache() }
                } label: {
                    Text("清理本书全部离线缓存（\(viewModel.bookCachedCount) 章）")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 18)
        .onChange(of: cacheService.progress?.completed) { _ in
            Task { await viewModel.refreshCacheStats() }
        }
    }

    private func cacheActionButton(title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accentColor)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(theme.mutedColor)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(theme.accentSoftColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
