import SwiftUI

struct BrowserStartPageView: View {
    @ObservedObject var viewModel: BrowserViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    let latestBook: BookRecord?
    let onResumeLatestBook: (BookRecord) -> Void
    let onAddBookmarkTap: () -> Void

    @State private var query: String = ""
    @FocusState private var isSearchFocused: Bool

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 4)

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 42)

                // 极简夸克风品牌标识
                VStack(spacing: 8) {
                    Text("清阅")
                        .font(.system(size: 40, weight: .bold, design: .serif))
                        .foregroundStyle(Color(hex: 0xC06A22))
                    Text("纯净沉浸小说模式 · 离线繁体转大陆简体")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 居中圆角搜索 / 网址输入框
                HStack(spacing: 10) {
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
                        HStack(spacing: 3) {
                            Text(settingsStore.settings.searchEngine.displayName)
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(hex: 0xC06A22).opacity(0.13), in: Capsule())
                        .foregroundStyle(Color(hex: 0xC06A22))
                    }

                    TextField("搜索书名或输入小说网址", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .focused($isSearchFocused)
                        .onSubmit {
                            let target = query
                            isSearchFocused = false
                            viewModel.submitAddress(target)
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Button {
                        let target = query
                        isSearchFocused = false
                        viewModel.submitAddress(target)
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.title3)
                            .foregroundStyle(query.trimmingCharacters(in: .whitespaces).isEmpty ? .gray.opacity(0.4) : Color(hex: 0xC06A22))
                    }
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
                .padding(.horizontal, 20)

                // 最近阅读快捷续读卡片
                if let book = latestBook {
                    Button {
                        onResumeLatestBook(book)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "book.closed.fill")
                                .font(.title3)
                                .foregroundStyle(Color(hex: 0xC06A22))
                                .frame(width: 40, height: 40)
                                .background(Color(hex: 0xC06A22).opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("继续阅读 · \(book.title)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(book.lastChapterTitle.isEmpty ? book.sourceHost : book.lastChapterTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                }

                // 快捷书签宫格
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("快捷书签")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(action: onAddBookmarkTap) {
                            Label("添加", systemImage: "plus")
                                .font(.caption.weight(.medium))
                        }
                    }
                    LazyVGrid(columns: gridColumns, spacing: 18) {
                        ForEach(viewModel.quickLinks.prefix(11)) { item in
                            Button {
                                viewModel.navigate(to: item.url)
                            } label: {
                                VStack(spacing: 6) {
                                    Text(item.title.first.map(String.init) ?? "网")
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(Color(hex: 0xC06A22))
                                        .frame(width: 48, height: 48)
                                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    Text(item.title)
                                        .font(.caption2)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    Task { await viewModel.removeBookmark(url: item.url) }
                                } label: {
                                    Label("删除书签", systemImage: "trash")
                                }
                            }
                        }
                        Button(action: onAddBookmarkTap) {
                            VStack(spacing: 6) {
                                Image(systemName: "plus")
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 48, height: 48)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                                            .foregroundStyle(.tertiary)
                                    )
                                Text("添加网址")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)

                // 功能特性轻提示
                VStack(alignment: .leading, spacing: 6) {
                    Label("打开任意小说章节页，底部自动弹出「进入小说模式」胶囊", systemImage: "sparkles")
                    Label("打开港台繁体目录页/书页，支持一键原地转为大陆简体", systemImage: "character.book.closed.zh")
                    Label("支持 GBK / GB18030 / Big5 自动解码与同章分页自动拼接", systemImage: "doc.on.doc")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(.secondarySystemBackground).opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemBackground))
    }
}
