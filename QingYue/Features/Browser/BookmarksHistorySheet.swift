import SwiftUI

struct BookmarksHistorySheet: View {
    @ObservedObject var viewModel: BrowserViewModel
    let onSelectURL: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    enum SectionTab: String, CaseIterable, Identifiable {
        case bookmarks = "书签"
        case history = "历史"
        var id: String { rawValue }
    }

    @State private var activeTab: SectionTab = .bookmarks
    @State private var showAddAlert = false
    @State private var newTitle = ""
    @State private var newURL = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("分类", selection: $activeTab) {
                    ForEach(SectionTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if activeTab == .bookmarks {
                    bookmarksList
                } else {
                    historyList
                }
            }
            .navigationTitle(activeTab.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if activeTab == .bookmarks {
                        Button {
                            newTitle = ""
                            newURL = ""
                            showAddAlert = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    } else if !viewModel.history.isEmpty {
                        Button("清空", role: .destructive) {
                            Task { await viewModel.clearHistory() }
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("添加常用书签", isPresented: $showAddAlert) {
                TextField("网站名称", text: $newTitle)
                TextField("网址（如 example.com）", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) {}
                Button("保存") {
                    Task { await viewModel.addBookmark(title: newTitle, url: newURL) }
                }
            }
        }
    }

    private var bookmarksList: some View {
        Group {
            if viewModel.bookmarks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bookmark")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("暂无书签")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(viewModel.bookmarks) { item in
                        Button {
                            dismiss()
                            onSelectURL(item.url)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(item.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await viewModel.removeBookmark(url: item.url) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var historyList: some View {
        Group {
            if viewModel.history.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("暂无浏览历史")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(viewModel.history) { item in
                        Button {
                            dismiss()
                            onSelectURL(item.url)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(item.host)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await viewModel.removeHistory(url: item.url) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
