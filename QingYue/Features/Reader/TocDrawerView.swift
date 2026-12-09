import SwiftUI
import UIKit

struct TocDrawerView: View {
    @ObservedObject var viewModel: ReaderViewModel
    let theme: ReaderTheme
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 抽屉头部
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.displayBookTitle)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(theme.titleColor)
                            .lineLimit(1)
                        Text(viewModel.tocItems.isEmpty
                            ? "章节目录"
                            : "共 \(viewModel.tocItems.count) 章 · 已缓存 \(viewModel.bookCachedCount) 章\(viewModel.isTocLoading ? " · 正在加载更多…" : "")")
                            .font(.caption2)
                            .foregroundStyle(theme.mutedColor)
                    }
                    Spacer()
                    Button {
                        viewModel.tocReversed.toggle()
                    } label: {
                        Text(viewModel.tocReversed ? "正序" : "倒序")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.mutedColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Button {
                        Task { await viewModel.loadTocIfNeeded(forceRefresh: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.mutedColor)
                            .padding(6)
                            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.mutedColor)
                            .padding(6)
                            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(theme.mutedColor)
                    TextField("搜索章节名（支持简体搜索）…", text: $viewModel.tocSearchQuery)
                        .font(.subheadline)
                        .foregroundStyle(theme.titleColor)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !viewModel.tocSearchQuery.isEmpty {
                        Button {
                            viewModel.tocSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(theme.mutedColor)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.borderColor).frame(height: 0.5)
            }

            // 章节列表
            if viewModel.effectiveTocURL.isEmpty {
                placeholderView("未在该页识别到目录链接")
            } else if viewModel.isTocLoading && viewModel.tocItems.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(theme.accentColor)
                    Text("正在抓取目录并繁转简…")
                        .font(.subheadline)
                        .foregroundStyle(theme.mutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredTocItems.isEmpty {
                placeholderView("暂无匹配章节")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(viewModel.filteredTocItems) { item in
                                let isCurrent = viewModel.activeChapter.map {
                                    NovelExtractor.isSameURL($0.url, item.url)
                                } ?? false
                                let normKey = NovelChapter.normalizeURLKey(item.url) ?? item.url
                                let isCached = viewModel.cachedChapterURLs.contains(normKey)

                                Button {
                                    Task { await viewModel.jumpToChapter(url: item.url, initialRatio: 0) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(viewModel.tr(item.title))
                                            .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                            .foregroundStyle(isCurrent ? theme.accentColor : theme.textColor)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                        Spacer()
                                        if isCurrent {
                                            Text("当前")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(theme.accentColor)
                                        } else if isCached {
                                            Text("已缓存")
                                                .font(.system(size: 10))
                                                .foregroundStyle(theme.mutedColor)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(isCurrent ? theme.accentSoftColor : .clear)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(theme.borderColor).frame(height: 0.5)
                                    }
                                }
                                .buttonStyle(.plain)
                                .id(item.id)
                            }
                        }
                    }
                    .onAppear {
                        scrollToCurrent(proxy: proxy)
                    }
                    .onChange(of: viewModel.tocItems.count) { _ in
                        scrollToCurrent(proxy: proxy)
                    }
                }
            }
        }
        .background(theme.surfaceColor.ignoresSafeArea())
        .shadow(color: .black.opacity(theme.isDark ? 0.55 : 0.18), radius: 24, x: 6)
    }

    private func placeholderView(_ message: String) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(theme.mutedColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
    }

    private func scrollToCurrent(proxy: ScrollViewProxy) {
        guard let currentURL = viewModel.activeChapter?.url,
              let match = viewModel.filteredTocItems.first(where: { NovelExtractor.isSameURL($0.url, currentURL) }) else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            proxy.scrollTo(match.id, anchor: .center)
        }
    }
}
