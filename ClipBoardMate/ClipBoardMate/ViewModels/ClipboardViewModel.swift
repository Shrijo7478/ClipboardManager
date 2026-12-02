import Foundation
import SwiftData
import AppKit
import Combine

enum ClipboardFilter: String, CaseIterable, Identifiable {
    case all
    case text
    case images
    case files

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all:
            return "All"
        case .text:
            return "Text"
        case .images:
            return "Images"
        case .files:
            return "Files"
        }
    }

    var symbol: String {
        switch self {
        case .all:
            return "square.grid.2x2"
        case .text:
            return "doc.text"
        case .images:
            return "photo"
        case .files:
            return "folder"
        }
    }
}

@MainActor
final class ClipboardViewModel: ObservableObject, ClipboardMonitorDelegate {
    @Published var items: [ClipboardItem] = []
    @Published var searchQuery: String = ""
    @Published var settings: AppSettings
    @Published var selectedFilter: ClipboardFilter = .all

    private let repository: ClipboardRepositoryProtocol
    private let monitor: ClipboardMonitor
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
        self.repository = ClipboardRepository(context: context)
        self.monitor = ClipboardMonitor()

        if let loaded = try? context.fetch(FetchDescriptor<AppSettings>()).first {
            self.settings = loaded
        } else {
            let defaults = AppSettings()
            context.insert(defaults)
            try? context.save()
            self.settings = defaults
        }

        self.monitor.delegate = self
        self.items = repository.fetchAll()
        applyAutoDeleteIfNeeded()
        monitor.start()
    }

    deinit {
        monitor.stop()
    }

    func didCaptureClipboardItem(_ item: ClipboardItem) {
        repository.addOrUpdate(item)
        enforceMaxHistorySize()
        applyAutoDeleteIfNeeded()
        items = repository.fetchAll()
    }

    var pinnedItems: [ClipboardItem] { filteredItems.filter { $0.pinned } }
    var recentItems: [ClipboardItem] { filteredItems.filter { !$0.pinned } }

    private var filteredItems: [ClipboardItem] {
        items.filter { item in

            // Filter by clipboard type
            let matchesType: Bool

            switch selectedFilter {
            case .all:
                matchesType = true

            case .text:
                matchesType = item.isText

            case .images:
                matchesType = item.isImage

            case .files:
                matchesType = item.isFile
            }

            guard matchesType else {
                return false
            }

            // Filter by search query
            let query = searchQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            guard !query.isEmpty else {
                return true
            }

            let text = item.textContent?.lowercased() ?? ""
            let fileName = item.fileName?.lowercased() ?? ""

            return text.contains(query) || fileName.contains(query)
        }
    }
    
    var hasVisibleItems: Bool {
        !filteredItems.isEmpty
    }
    
    func togglePin(_ item: ClipboardItem) {
        item.pinned.toggle()
        try? context.save()
        items = repository.fetchAll()
    }

    func deleteItem(_ item: ClipboardItem) {
        repository.delete(item)
        items = repository.fetchAll()
    }

    func clearAll() {
        repository.clearAll()
        items = []
    }

    func copyToPasteboard(_ item: ClipboardItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if item.isText, let text = item.textContent {
            pb.setString(text, forType: .string)
        } else if item.isImage, let data = item.imageData, let nsImage = NSImage(data: data) {
            pb.writeObjects([nsImage])
        } else if item.isFile, let path = item.fileURL {
            let url = URL(fileURLWithPath: path)
            pb.writeObjects([url as NSURL])
        }
    }

    func updateAutoDelete(option: AutoDeleteOption) {
        settings.autoDeleteOption = option
        try? context.save()
        applyAutoDeleteIfNeeded()
        items = repository.fetchAll()
    }

    func updateMaxHistory(_ max: Int) {
        settings.maxHistoryItems = max
        try? context.save()
        enforceMaxHistorySize()
        items = repository.fetchAll()
    }

    private func applyAutoDeleteIfNeeded() {
        let days = settings.autoDeleteOption.rawValue
        if days > 0 { repository.deleteOlderThan(days: days) }
    }

    private func enforceMaxHistorySize() {
        let all = repository.fetchAll()
        let max = settings.maxHistoryItems
        guard all.count > max, max > 0 else { return }
        let toDelete = all.dropFirst(max)
        for item in toDelete { context.delete(item) }
        try? context.save()
    }
}
