import Combine
import Foundation

@MainActor
final class BookshelfViewModel: ObservableObject {
    @Published private(set) var books: [BookRecord] = []
    @Published private(set) var totalCachedCount: Int = 0
    @Published var searchText: String = ""

    private let database: DatabaseManager

    init(database: DatabaseManager = .shared) {
        self.database = database
    }

    var filteredBooks: [BookRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return books }
        return books.filter {
            $0.title.lowercased().contains(query)
                || $0.lastChapterTitle.lowercased().contains(query)
                || $0.sourceHost.lowercased().contains(query)
        }
    }

    func reload() async {
        books = await database.fetchBooks()
        totalCachedCount = await database.totalCachedChapterCount()
    }

    func togglePin(_ book: BookRecord) async {
        await database.togglePinBook(id: book.id)
        await reload()
    }

    func remove(_ book: BookRecord) async {
        await database.removeBook(id: book.id, alsoDeleteCache: true)
        await reload()
    }

    func clearCache(for book: BookRecord) async {
        await database.clearCachedChapters(bookID: book.id)
        await reload()
    }

    func clearAllCaches() async {
        await database.clearAllCachedChapters()
        await reload()
    }
}
