//
//  TransactionImportViewModel.swift
//  Expense Tracker
//
//  Owns: only the @Published UI state that views observe and the two
//  user-driven write operations (category assignment, database save).
//
//  All I/O is delegated to TransactionImportService.  This class has no
//  regex, no network calls, no PDF or CSV logic of any kind.
//
//  Replaces: CSVViewModel.swift
//  Breaking changes for callers:
//    - Property `transactions`        → `pendingTransactions`
//    - Property `content`/`headers`/`rows` still present for CSV preview.
//    - `shopViewModel` is still `@Published` so existing views that read it
//      directly continue to compile unchanged.
//

import SwiftUI
import SwiftData

@MainActor
final class TransactionImportViewModel: ObservableObject {

    // MARK: – @Published UI state

    /// Transactions awaiting manual category assignment before saving.
    @Published var pendingTransactions:       [Transaction] = []
    /// Whether the category-picker sheet should be shown.
    @Published var isCategoryPickerPresented: Bool          = false
    /// Currently selected transaction in the picker.
    @Published var selectedTransaction:       Transaction?  = nil
    /// Category being assigned (bound by the picker view).
    @Published var categoryToAssign:          Category?     = nil
    /// CSV column headers (non-empty after a CSV import).
    @Published var csvHeaders:                [CSVHeader]   = []
    /// CSV rows (non-empty after a CSV import, for preview).
    @Published var csvRows:                   [CSVRow]      = []
    /// Exposed so views that reference shopViewModel directly still compile.
    @Published var shopViewModel = ShopCategoryViewModel()

    // MARK: – Dependencies

    private lazy var importService = TransactionImportService(
        shopViewModel: shopViewModel,
        tint:          tints.randomElement()!
    )

    // MARK: – File Import Entry Point

    func handleFileImport(for result: Result<URL, Error>, context: ModelContext) {
        switch result {
        case .success(let url):
            Task { await processURL(url, context: context) }
        case .failure(let error):
            print("Error loading file: \(error)")
        }
    }

    // MARK: – Private Import Routing

    private func processURL(_ url: URL, context: ModelContext) async {
        let ext      = url.pathExtension.lowercased()
        let fileName = url.lastPathComponent.lowercased()

        do {
            let outcome: ImportOutcome

            switch ext {
            case "csv":
                guard url.startAccessingSecurityScopedResource() else { return }
                defer { url.stopAccessingSecurityScopedResource() }
                guard let content = try? String(contentsOf: url, encoding: .utf8) else {
                    print("❌ Could not decode CSV file.")
                    return
                }
                outcome = try await importService.importCSV(content: content, context: context)

            case "pdf":
                // File-name heuristic chooses the correct parser.
                // Refactor tip: replace this with a proper format-detection
                // strategy (e.g. inspect the first page for key strings) to
                // avoid tight coupling to specific file names.
                if fileName.contains("martie") && fileName.contains("iunie 2025") {
                    outcome = await importService.importRomanianBankPDF(url: url, context: context)
                } else {
                    outcome = await importService.importWisePDF(url: url, context: context)
                }

            default:
                print("Unsupported file type: \(ext)")
                return
            }

            applyOutcome(outcome)

        } catch {
            print("❌ Import failed: \(error)")
        }
    }

    private func applyOutcome(_ outcome: ImportOutcome) {
        csvHeaders                = outcome.csvHeaders
        csvRows                   = outcome.csvRows
        pendingTransactions       = outcome.pendingCategoryAssignment
        isCategoryPickerPresented = !outcome.pendingCategoryAssignment.isEmpty
    }

    // MARK: – Category Assignment

    /// Updates the in-memory shopCategory for a pending transaction.
    /// Call `saveTransactionsToDatabase` afterwards to persist.
    func updateTransactionCategory(transaction: Transaction, category: String) {
        guard let index = pendingTransactions.firstIndex(where: { $0.id == transaction.id })
        else { return }
        pendingTransactions[index].shopCategory = category
    }

    // MARK: – Database Save

    /// Inserts all pending transactions that have a shopCategory into
    /// SwiftData and saves new shops to Firebase.
    func saveTransactionsToDatabase(context: ModelContext) {
        var uniqueShops: [String: Shop] = [:]

        for transaction in pendingTransactions {
            guard !transaction.shopCategory.isEmpty else {
                print("⚠️ Skipping \(transaction.title) — no shop category assigned.")
                continue
            }

            context.insert(transaction)

            if uniqueShops[transaction.title] == nil {
                uniqueShops[transaction.title] = Shop(
                    title:    transaction.title,
                    category: transaction.shopCategory
                )
            }
        }

        let shopSet = Set(uniqueShops.values)
        Task {
            await shopViewModel.saveShopsToDatabase(shopSet)
        }
    }
}
