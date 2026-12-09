import SwiftUI

struct BrowserView: View {
    @ObservedObject var viewModel: BrowserViewModel
    @EnvironmentObject private var settingsStore: SettingsStore

    let latestBook: BookRecord?
    let onEnterReader: (NovelChapter) -> Void
    let onResumeLatestBook: (BookRecord) -> Void

    @State private var isEditingAddress = false
    @State private var editableAddress = ""
    @State private var showBookmarksSheet = false
    @State private var showAddBookmarkAlert = false
    @State private var newBookmarkTitle = ""
    @State private var newBookmarkURL = ""
    @FocusState private var addressFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                QuarkWebView(
                    viewModel: viewModel,
                    adBlockEnabled: settingsStore.settings.adBlockEnabled,
                    convertMode: settingsStore.settings.convertMode,
                    convertQuotes: settingsStore.settings.convertQuotes
                )
                .opacity(viewModel.isShowingStartPage ? 0 : 1)
                .allowsHitTesting(!viewModel.isShowingStartPage)

                if viewModel.isShowingStartPage {
                    BrowserStartPageView(
                        viewModel: viewModel,
                        latestBook: latestBook,
                        onResumeLatestBook: onResumeLatestBook,
                        onAddBookmarkTap: {
                            newBookmarkTitle = ""
                            newBookmarkURL = ""
                            showAddBookmarkAlert = true
                        }
                    )
                }

                // 底部悬浮智能入口胶囊（小说模式 / 原地繁转简）
                VStack {
                    if let toast = viewModel.toastMessage {
                        Text(toast)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.84), in: Capsule())
                            .padding(.top, 12)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    Spacer()

                    if !viewModel.isShowingStartPage {
                        if viewModel.showReaderBanner, let chapter = viewModel.detectedChapter {
                            readerEntryCapsule(for: chapter)
                                .padding(.bottom, 12)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else if viewModel.showTraditionalBanner || viewModel.isPageConvertedInPlace {
                            traditionalConvertCapsule
                                .padding(.bottom, 12)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.85), value: viewModel.showReaderBanner)
                .animation(.spring(response: 0.28, dampingFraction: 0.85), value: viewModel.showTraditionalBanner)
                .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
            }

            // 细长网页加载进度条
            if viewModel.isLoading && !viewModel.isShowingStartPage {
                ProgressView(value: viewModel.estimatedProgress)
                    .progressViewStyle(.linear)
                    .tint(Color(hex: 0xC06A22))
                    .frame(height: 2)
            } else {
                Divider()
            }

            // 夸克风单手底部地址与导航栏
            bottomToolbar
        }
        .onChange(of: viewModel.pendingAutoEnterChapter) { chapter in
            if let chapter {
                viewModel.pendingAutoEnterChapter = nil
                onEnterReader(chapter)
            }
        }
        .sheet(isPresented: $showBookmarksSheet) {
            BookmarksHistorySheet(viewModel: viewModel) { url in
                viewModel.navigate(to: url)
            }
        }
        .alert("添加常用书签", isPresented: $showAddBookmarkAlert) {
            TextField("网站名称", text: $newBookmarkTitle)
            TextField("网址（如 example.com）", text: $newBookmarkURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("保存") {
                Task { await viewModel.addBookmark(title: newBookmarkTitle, url: newBookmarkURL) }
            }
        }
    }

    private func readerEntryCapsule(for chapter: NovelChapter) -> some View {
        HStack(spacing: 6) {
            Button {
                onEnterReader(chapter)
            } label: {
                HStack(spacing: 6) {
                    Text("📖")
                    Text("进入小说模式（自动繁转简）")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(
                        colors: [Color(hex: 0x2563EB), Color(hex: 0x4F46E5)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Capsule()
                )
                .shadow(color: Color(hex: 0x2563EB).opacity(0.35), radius: 10, y: 4)
            }

            Menu {
                Button {
                    Task { await viewModel.enableAutoEnterForHost(chapter.host) }
                    onEnterReader(chapter)
                } label: {
                    Label("记住本站自动进入并阅读", systemImage: "bolt.fill")
                }
                Button {
                    viewModel.toggleInPlaceTraditionalConversion()
                } label: {
                    Label(viewModel.isPageConvertedInPlace ? "恢复网页原繁体" : "仅原地繁转简当前页", systemImage: "character.book.closed.zh")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.75), in: Circle())
            }

            Button {
                viewModel.showReaderBanner = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 28, height: 28)
                    .background(.black.opacity(0.65), in: Circle())
            }
            .accessibilityLabel("隐藏小说模式提示")
        }
        .padding(.horizontal, 12)
    }

    private var traditionalConvertCapsule: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.toggleInPlaceTraditionalConversion()
            } label: {
                Label(
                    viewModel.isPageConvertedInPlace ? "已转大陆简体 · 点此恢复" : "繁→简 一键转换当前页",
                    systemImage: viewModel.isPageConvertedInPlace ? "arrow.uturn.backward.circle.fill" : "character.book.closed.zh.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    (viewModel.isPageConvertedInPlace ? Color(hex: 0x217346) : Color(hex: 0x1F2430).opacity(0.90)),
                    in: Capsule()
                )
                .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
            }

            Button {
                viewModel.showTraditionalBanner = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 26, height: 26)
                    .background(.black.opacity(0.62), in: Circle())
            }
        }
    }

    private var bottomToolbar: some View {
        HStack(spacing: 8) {
            if isEditingAddress {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField("输入网址或搜索关键词", text: $editableAddress)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .focused($addressFieldFocused)
                        .onSubmit {
                            let target = editableAddress
                            isEditingAddress = false
                            addressFieldFocused = false
                            viewModel.submitAddress(target)
                        }
                    if !editableAddress.isEmpty {
                        Button {
                            editableAddress = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color(.secondarySystemBackground), in: Capsule())

                Button("取消") {
                    isEditingAddress = false
                    addressFieldFocused = false
                }
                .font(.subheadline)
            } else {
                Button {
                    viewModel.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 32, height: 36)
                }
                .disabled(!viewModel.canGoBack && viewModel.isShowingStartPage)

                Button {
                    viewModel.goForward()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 32, height: 36)
                }
                .disabled(!viewModel.canGoForward)

                // 中央胶囊地址栏
                HStack(spacing: 6) {
                    if !viewModel.isShowingStartPage, let chapter = viewModel.detectedChapter, !viewModel.showReaderBanner {
                        Button {
                            onEnterReader(chapter)
                        } label: {
                            Image(systemName: "book.fill")
                                .font(.caption)
                                .foregroundStyle(Color(hex: 0xC06A22))
                        }
                    }
                    Button {
                        editableAddress = viewModel.isShowingStartPage ? "" : viewModel.currentURLString
                        isEditingAddress = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            addressFieldFocused = true
                        }
                    } label: {
                        Text(viewModel.displayAddressText)
                            .font(.subheadline)
                            .foregroundStyle(viewModel.isShowingStartPage ? .secondary : .primary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    if !viewModel.isShowingStartPage {
                        Button {
                            viewModel.reloadOrStop()
                        } label: {
                            Image(systemName: viewModel.isLoading ? "xmark" : "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color(.secondarySystemBackground), in: Capsule())

                Button {
                    showBookmarksSheet = true
                } label: {
                    Image(systemName: "book")
                        .frame(width: 32, height: 36)
                }

                Menu {
                    if !viewModel.isShowingStartPage {
                        Button {
                            viewModel.forceExtractCurrentChapter { chap in
                                if let chap { onEnterReader(chap) }
                            }
                        } label: {
                            Label("进入小说阅读模式", systemImage: "text.book.closed")
                        }
                        Button {
                            viewModel.toggleInPlaceTraditionalConversion()
                        } label: {
                            Label(
                                viewModel.isPageConvertedInPlace ? "恢复网页原繁体" : "原地繁转简当前页",
                                systemImage: "character.book.closed.zh"
                            )
                        }
                        Button {
                            Task { await viewModel.toggleBookmarkForCurrentPage() }
                        } label: {
                            Label(
                                viewModel.isCurrentBookmarked ? "取消当前书签" : "收藏当前网页",
                                systemImage: viewModel.isCurrentBookmarked ? "bookmark.slash" : "bookmark.fill"
                            )
                        }
                        if !viewModel.currentHost.isEmpty {
                            Button {
                                Task { await viewModel.toggleAutoEnterForCurrentHost() }
                            } label: {
                                Label(
                                    viewModel.isCurrentHostAutoEnter ? "取消本站自动进入小说模式" : "记住本站自动进入小说模式",
                                    systemImage: viewModel.isCurrentHostAutoEnter ? "bolt.slash" : "bolt.fill"
                                )
                            }
                        }
                        Button {
                            viewModel.goHome()
                        } label: {
                            Label("返回浏览器首页", systemImage: "house")
                        }
                        Divider()
                    }
                    Button {
                        settingsStore.update { $0.adBlockEnabled.toggle() }
                        viewModel.showToast(settingsStore.settings.adBlockEnabled ? "已开启网页广告拦截" : "已关闭网页广告拦截")
                    } label: {
                        Label(
                            settingsStore.settings.adBlockEnabled ? "广告拦截：已开启" : "广告拦截：已关闭",
                            systemImage: settingsStore.settings.adBlockEnabled ? "shield.checkered" : "shield.slash"
                        )
                    }
                    Menu {
                        ForEach(SearchEngine.allCases) { engine in
                            Button {
                                settingsStore.update { $0.searchEngine = engine }
                            } label: {
                                if settingsStore.settings.searchEngine == engine {
                                    Label(engine.displayName, systemImage: "checkmark")
                                } else {
                                    Text(engine.displayName)
                                }
                            }
                        }
                    } label: {
                        Label("搜索引擎（\(settingsStore.settings.searchEngine.displayName)）", systemImage: "magnifyingglass")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 32, height: 36)
                }
            }
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
