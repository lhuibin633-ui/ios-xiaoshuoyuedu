import SwiftUI

/// 全屏阅读器启动负载（可携带已解析好的首章秒开，或从书架传入章节 URL 加载）
struct ReaderLaunchPayload: Identifiable {
    let id = UUID()
    let initialChapter: NovelChapter?
    let chapterURL: String
    let bookID: String
    let fallbackBookTitle: String
    let fallbackTocURL: String
}

enum AppTab: Hashable {
    case bookshelf
    case browser
}

struct RootTabView: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService
    @EnvironmentObject private var speechManager: SpeechManager

    @StateObject private var bookshelfVM = BookshelfViewModel()
    @StateObject private var browserVM = BrowserViewModel()
    @State private var selectedTab: AppTab = .bookshelf
    @State private var readerPayload: ReaderLaunchPayload?

    var body: some View {
        TabView(selection: $selectedTab) {
            BookshelfView(
                viewModel: bookshelfVM,
                onOpenBook: { book in
                    readerPayload = ReaderLaunchPayload(
                        initialChapter: nil,
                        chapterURL: book.lastChapterURL,
                        bookID: book.id,
                        fallbackBookTitle: book.title,
                        fallbackTocURL: book.tocURL
                    )
                },
                onOpenInBrowser: { url in
                    selectedTab = .browser
                    browserVM.navigate(to: url)
                },
                onSwitchToBrowser: {
                    selectedTab = .browser
                }
            )
            .tabItem {
                Label("书架", systemImage: "books.vertical.fill")
            }
            .tag(AppTab.bookshelf)

            BrowserView(
                viewModel: browserVM,
                latestBook: bookshelfVM.books.first,
                onEnterReader: { chapter in
                    let bookID = NovelChapter.makeBookID(
                        tocURL: chapter.tocURL,
                        chapterURL: chapter.url,
                        bookTitle: chapter.bookTitle
                    )
                    readerPayload = ReaderLaunchPayload(
                        initialChapter: chapter,
                        chapterURL: chapter.url,
                        bookID: bookID,
                        fallbackBookTitle: settingsStore.convert(chapter.bookTitle),
                        fallbackTocURL: chapter.tocURL
                    )
                },
                onResumeLatestBook: { book in
                    readerPayload = ReaderLaunchPayload(
                        initialChapter: nil,
                        chapterURL: book.lastChapterURL,
                        bookID: book.id,
                        fallbackBookTitle: book.title,
                        fallbackTocURL: book.tocURL
                    )
                }
            )
            .tabItem {
                Label("发现", systemImage: "safari.fill")
            }
            .tag(AppTab.browser)
        }
        .tint(Color(hex: 0xC06A22))
        .task {
            await bookshelfVM.reload()
            await browserVM.loadStoredData()
        }
        .onChange(of: selectedTab) { newTab in
            if newTab == .bookshelf {
                Task { await bookshelfVM.reload() }
            }
        }
        .onChange(of: cacheService.progress?.isRunning) { running in
            if running == false {
                Task { await bookshelfVM.reload() }
            }
        }
        .fullScreenCover(item: $readerPayload, onDismiss: {
            Task { await bookshelfVM.reload() }
        }) { payload in
            ReaderContainerView(
                payload: payload,
                systemIsDark: systemColorScheme == .dark,
                onExit: { lastChapter in
                    if let lastChapter {
                        browserVM.markRecentlyExited(url: lastChapter.url)
                    }
                    readerPayload = nil
                },
                onOpenSourceURL: { url in
                    browserVM.markRecentlyExited(url: url)
                    readerPayload = nil
                    selectedTab = .browser
                    browserVM.navigate(to: url)
                }
            )
            .environmentObject(settingsStore)
            .environmentObject(cacheService)
            .environmentObject(speechManager)
        }
    }
}
