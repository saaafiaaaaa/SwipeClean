import SwiftUI
import Photos

@MainActor
final class LibraryViewModel: ObservableObject {
    enum Decision: String, Codable { case keep, delete, later }
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Todas", screenshots = "Capturas", videos = "Vídeos", large = "Pesadas", blurry = "Borrosas", duplicates = "Duplicados", similar = "Parecidas", bursts = "Ráfagas"
        var id: String { rawValue }
    }
    @Published var authorized = false
    @Published var loading = true
    @Published var items: [MediaItem] = []
    @Published var filter: Filter = .all
    @Published var decisions: [String: Decision] = [:]
    @Published var currentID: String?
    @Published var showingSummary = false
    @Published var errorMessage: String?
    @Published var analyzing = false
    @Published var analysisProgress = 0.0
    @Published var analysis = AnalysisResult()
    private var history: [(String, Decision?)] = []
    private let storeKey = "SwipeCleanDecisionsV1"

    init() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let saved = try? JSONDecoder().decode([String: Decision].self, from: data) { decisions = saved }
    }

    var visible: [MediaItem] {
        let filtered: [MediaItem]
        switch filter {
        case .all: filtered = items
        case .screenshots: filtered = items.filter { $0.asset.mediaType == .image && $0.asset.mediaSubtypes.contains(.photoScreenshot) }
        case .videos: filtered = items.filter { $0.asset.mediaType == .video }
        case .large: filtered = items.sorted { (analysis.sizes[$0.id] ?? 0) > (analysis.sizes[$1.id] ?? 0) }
        case .blurry: filtered = items.filter { analysis.blurry.contains($0.id) }
        case .duplicates: filtered = items.filter { analysis.duplicates.contains($0.id) }
        case .similar: filtered = items.filter { analysis.similar.contains($0.id) }
        case .bursts: filtered = items.filter { $0.asset.representsBurst || $0.asset.burstIdentifier != nil }
        }
        return filtered.filter { decisions[$0.id] == nil }
    }
    var current: MediaItem? {
        if let currentID, let found = visible.first(where: { $0.id == currentID }) { return found }
        return visible.first
    }
    var deleteIDs: [String] { items.filter { decisions[$0.id] == .delete }.map(\.id) }
    var reviewedCount: Int { decisions.values.filter { $0 != .later }.count }
    var pendingBytes: Int64 { deleteIDs.reduce(0) { $0 + (analysis.sizes[$1] ?? 0) } }

    func load() async {
        loading = true
        let status = await PhotoKitService.shared.authorization()
        authorized = status == .authorized
        if authorized {
            items = PhotoKitService.shared.fetch()
            let valid = Set(items.map(\.id))
            decisions = decisions.filter { valid.contains($0.key) }
            save()
            currentID = nil
        }
        loading = false
    }
    func choose(_ decision: Decision) {
        guard let item = current else { return }
        history.append((item.id, decisions[item.id]))
        decisions[item.id] = decision
        currentID = nil
        save()
    }
    func undo() {
        guard let last = history.popLast() else { return }
        decisions[last.0] = last.1
        currentID = last.0
        save()
    }
    func changeFilter(_ newFilter: Filter) { filter = newFilter; currentID = nil }
    private func save() {
        if let data = try? JSONEncoder().encode(decisions) { UserDefaults.standard.set(data, forKey: storeKey) }
    }
    func analyze() {
        guard !analyzing else { return }
        analyzing = true
        analysisProgress = 0
        let assets = items
        Task {
            let result = await AnalysisService.shared.analyze(assets) { progress in
                Task { @MainActor in self.analysisProgress = progress }
            }
            analysis = result
            analyzing = false
        }
    }
    func deleteSelected() async {
        let ids = deleteIDs
        guard !ids.isEmpty else { return }
        do {
            // Small batches limit PhotoKit transaction size; iOS asks for native confirmation.
            for start in stride(from: 0, to: ids.count, by: 100) {
                let batch = Array(ids[start..<min(start + 100, ids.count)])
                try await PhotoKitService.shared.delete(batch)
                for id in batch { decisions.removeValue(forKey: id) }
                save()
            }
            showingSummary = false
            await load()
        } catch {
            errorMessage = "No se pudo completar el borrado: \(error.localizedDescription)"
            await load()
        }
    }
}
