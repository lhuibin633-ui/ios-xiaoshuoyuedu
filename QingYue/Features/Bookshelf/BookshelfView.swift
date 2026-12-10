import SwiftUI

struct BookshelfView: View {
    @ObservedObject var viewModel: BookshelfViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService

    let onOpenBook: (BookRecord) -> Void
    let onOpenInBrowser: (String) -> Void
    let onSwitchToBrowser: () -> Void

    @State private var showClearAllConfirm = false
    @State private var bookPendingDelete: BookRecord?
    @State private var bookPendingRename: BookRecord?
    @State private var renameDraft: String = ""

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Group {
                    if viewModel.books.isEmpty {
                        emptyStateView
                    } else {
                        bookListView
                    }
                }

                if let prog = cacheService.progress {
                    cacheProgressBanner(prog)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let toast = viewModel.statusToast {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.84), in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.22), value: viewModel.statusToast)
            .navigationTitle("清阅书架")
            .searchable(text: $viewModel.searchText, prompt: "搜索书名、章节或站点")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: onSwitchToBrowser) {
                        Label("找书", systemImage: "magnifyingglass")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        if viewModel.isCheckingUpdates {
                            ProgressView()
                                .scaleEffect(0.85)
                        }
                        Menu {
                            Button {
                                Task { await viewModel.checkUpdates() }
                            } label: {
                                Label("检查追更新章节", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(viewModel.isCheckingUpdates || viewModel.books.isEmpty)
                            Divider()
                            Text("已离线缓存共 \(viewModel.totalCachedCount) 章")
                            Divider()
                            Button(role: .destructive) {
                                showClearAllConfirm = true
                            } label: {
                                Label("清空全部离线缓存", systemImage: "trash")
                            }
                            .disabled(viewModel.totalCachedCount == 0)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .refreshable {
                await viewModel.checkUpdates()
            }
            .alert(
                "重命名书名",
                isPresented: Binding(
                    get: { bookPendingRename != nil },
                    set: { if !$0 { bookPendingRename = nil } }
                )
            ) {
                TextField("输入新书名", text: $renameDraft)
                Button("取消", role: .cancel) { bookPendingRename = nil }
                Button("保存") {
                    if let book = bookPendingRename {
                        let newName = renameDraft
                        Task { await viewModel.renameBook(book, newTitle: newName) }
                    }
                    bookPendingRename = nil
                }
            } message: {
                Text("手动修改后的书名将保留，不会在下次阅读时被网页标题覆盖。")
            }
            .confirmationDialog("清空全部离线缓存？", isPresented: $showClearAllConfirm, titleVisibility: .visible) {
                Button("清空 \(viewModel.totalCachedCount) 章缓存", role: .destructive) {
                    Task { await viewModel.clearAllCaches() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不会删除书架收藏记录和阅读进度。")
            }
            .confirmationDialog(
                "移出书架？",
                isPresented: Binding(
                    get: { bookPendingDelete != nil },
                    set: { if !$0 { bookPendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let book = bookPendingDelete {
                    Button("移出《\(book.title)》并清理缓存", role: .destructive) {
                        Task { await viewModel.remove(book) }
                        bookPendingDelete = nil
                    }
                }
                Button("取消", role: .cancel) { bookPendingDelete = nil }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(hex: 0xF5EFE1))
                    .frame(width: 86, height: 86)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(Color(hex: 0xC06A22))
            }
            Text("书架空空如也")
                .font(.title3.weight(.semibold))
            Text("前往「发现」标签用内置浏览器打开任意中文或港台小说站，进入小说模式后将自动加入书架并精准繁转简。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Button(action: onSwitchToBrowser) {
                Label("去浏览器看书", systemImage: "safari")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Color(hex: 0xC06A22), in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bookListView: some View {
        List {
            ForEach(viewModel.filteredBooks) { book in
                Button {
                    onOpenBook(book)
                } label: {
                    BookRowView(book: book)
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        Task { await viewModel.togglePin(book) }
                    } label: {
                        Label(book.isPinned ? "取消置顶" : "置顶", systemImage: book.isPinned ? "pin.slash" : "pin")
                    }
                    .tint(Color(hex: 0xC06A22))
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        bookPendingDelete = book
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button {
                        onOpenBook(book)
                    } label: {
                        Label("继续阅读", systemImage: "book.fill")
                    }
                    Button {
                        Task { await viewModel.togglePin(book) }
                    } label: {
                        Label(book.isPinned ? "取消置顶" : "置顶本书", systemImage: book.isPinned ? "pin.slash" : "pin")
                    }
                    Button {
                        renameDraft = book.title
                        bookPendingRename = book
                    } label: {
                        Label("重命名书名", systemImage: "pencil")
                    }
                    Divider()
                    Button {
                        cacheService.startBatchDownload(
                            bookID: book.id,
                            bookTitle: book.title,
                            currentChapterURL: book.lastChapterURL,
                            tocURL: book.tocURL,
                            count: 20,
                            customFilters: settingsStore.settings.customFilters
                        )
                    } label: {
                        Label("缓存后续 20 章", systemImage: "arrow.down.circle")
                    }
                    Button {
                        cacheService.startBatchDownload(
                            bookID: book.id,
                            bookTitle: book.title,
                            currentChapterURL: book.lastChapterURL,
                            tocURL: book.tocURL,
                            count: 50,
                            customFilters: settingsStore.settings.customFilters
                        )
                    } label: {
                        Label("缓存后续 50 章", systemImage: "arrow.down.circle.fill")
                    }
                    Button {
                        cacheService.startBatchDownload(
                            bookID: book.id,
                            bookTitle: book.title,
                            currentChapterURL: book.lastChapterURL,
                            tocURL: book.tocURL,
                            count: 100,
                            customFilters: settingsStore.settings.customFilters
                        )
                    } label: {
                        Label("缓存后续 100 章", systemImage: "tray.and.arrow.down")
                    }
                    Button {
                        cacheService.startBatchDownload(
                            bookID: book.id,
                            bookTitle: book.title,
                            currentChapterURL: book.lastChapterURL,
                            tocURL: book.tocURL,
                            count: OfflineCacheService.cacheAllCount,
                            customFilters: settingsStore.settings.customFilters
                        )
                    } label: {
                        Label("缓存后面全部", systemImage: "tray.and.arrow.down.fill")
                    }
                    if book.cachedChapterCount > 0 {
                        Button {
                            Task { await viewModel.clearCache(for: book) }
                        } label: {
                            Label("清理本书缓存（\(book.cachedChapterCount) 章）", systemImage: "xmark.bin")
                        }
                    }
                    Divider()
                    Button {
                        onOpenInBrowser(book.lastChapterURL)
                    } label: {
                        Label("在浏览器打开原页", systemImage: "safari")
                    }
                    Button(role: .destructive) {
                        bookPendingDelete = book
                    } label: {
                        Label("移出书架", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) {
            if cacheService.progress != nil {
                Color.clear.frame(height: 82)
            }
        }
    }

    private func cacheProgressBanner(_ prog: OfflineCacheProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: prog.isRunning ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(prog.isRunning ? Color(hex: 0xC06A22) : .green)
                Text(prog.isRunning ? "正在缓存《\(prog.bookTitle)》" : "缓存完成《\(prog.bookTitle)》")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(prog.completed)/\(prog.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if prog.isRunning {
                    Button("取消") {
                        cacheService.cancelBatchDownload()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                } else {
                    Button {
                        cacheService.dismissProgressBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ProgressView(value: prog.fraction)
                .tint(Color(hex: 0xC06A22))
            if !prog.currentTitle.isEmpty {
                Text(prog.isRunning ? prog.currentTitle : (cacheService.lastFinishedMessage ?? ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

private struct BookRowView: View {
    let book: BookRecord

    private static let palette: [UInt32] = [0x8E5A3C, 0x3D6B5E, 0x3F5C8A, 0x6E4C7A, 0x5B6270, 0x9C6B2F]

    private var coverColor: Color {
        let hash = book.title.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return Color(hex: Self.palette[abs(hash) % Self.palette.count])
    }

    private var leadingChar: String {
        book.title.first.map(String.init) ?? "书"
    }

    private var relativeTimeText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: book.updatedAt, relativeTo: Date())
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(coverColor.gradient)
                Rectangle()
                    .fill(.black.opacity(0.18))
                    .frame(width: 5)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .padding(.leading, 4)
                Text(leadingChar)
                    .font(.system(size: 22, weight: .bold, design: .serif))
                    .foregroundStyle(.white.opacity(0.94))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, 4)
            }
            .frame(width: 48, height: 64)
            .shadow(color: coverColor.opacity(0.25), radius: 4, y: 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if book.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(Color(hex: 0xC06A22))
                    }
                    Text(book.title)
                        .font(.headline)
                        .lineLimit(1)
                    if book.unreadChapterCount > 0 {
                        Text("更新 \(book.unreadChapterCount) 章")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.14), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
                Text(book.lastChapterTitle.isEmpty ? book.sourceHost : book.lastChapterTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if book.unreadChapterCount > 0 && !book.latestChapterTitle.isEmpty {
                    Text("最新：\(book.latestChapterTitle)")
                        .font(.caption)
                        .foregroundStyle(Color(hex: 0xC06A22))
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(book.sourceHost)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    if book.cachedChapterCount > 0 {
                        Text("已缓存 \(book.cachedChapterCount) 章")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(hex: 0xC06A22).opacity(0.13), in: Capsule())
                            .foregroundStyle(Color(hex: 0xC06A22))
                    }
                    Spacer()
                    Text(relativeTimeText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
