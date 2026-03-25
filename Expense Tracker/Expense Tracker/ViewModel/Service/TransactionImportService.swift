//
//  TransactionImportService.swift
//  Expense Tracker
//
//  Owns: orchestrating the full import pipeline:
//    1. Choose the right parser for the file format.
//    2. Fetch exchange rates when needed.
//    3. Query Firebase for known stores.
//    4. Run deduplication against the local SwiftData store.
//    5. Insert auto-categorised transactions into SwiftData.
//    6. Return the remainder to the ViewModel for manual category assignment.
//
//  Has no @Published properties and no SwiftUI dependency — it is a plain
//  Swift actor that can be tested without a live UI.
//

import Foundation
import SwiftData

// MARK: – Outcome

/// The result of a complete import run, consumed by TransactionImportViewModel.
struct ImportOutcome {
    /// Number of transactions inserted directly because their store was
    /// already known in Firebase.
    let insertedCount: Int
    /// Transactions that need the user to pick a category before saving.
    let pendingCategoryAssignment: [Transaction]
    /// Non-empty only when the imported file was a CSV.
    let csvHeaders: [CSVHeader]
    let csvRows:    [CSVRow]
}

// MARK: – Service

actor TransactionImportService {

    // MARK: – Dependencies

    private let exchangeService: ExchangeRateService
    private let shopViewModel:   ShopCategoryViewModel
    private let tint:            TintColor

    // MARK: – Initialisation

    init(
        exchangeService: ExchangeRateService  = .shared,
        shopViewModel:   ShopCategoryViewModel,
        tint:            TintColor = tints.randomElement()!
    ) {
        self.exchangeService = exchangeService
        self.shopViewModel   = shopViewModel
        self.tint            = tint
    }

    // MARK: – Public Entry Points

    /// Imports a Revolut-style CSV.
    func importCSV(content: String, context: ModelContext) async throws -> ImportOutcome {
        let localCurrency = Locale.current.currency?.identifier ?? "RON"

        let needsRates = content
            .components(separatedBy: .newlines)
            .dropFirst()          // skip the header row
            .contains { line in
                let cols = line.components(separatedBy: ",")
                guard cols.count > 7 else { return false }
                return cols[7].trimmingCharacters(in: .whitespacesAndNewlines) != localCurrency
            }

        let rates: [String: Double]
        if needsRates {
            rates = await exchangeService.fetchRates() ?? [:]
        } else {
            print("No foreign-currency rows — skipping exchange-rate fetch.")
            rates = [:]
        }

        let result = try CSVImportParser(tint: tint).parse(content: content, exchangeRates: rates)

        return await finalize(
            candidates: result.transactions,
            context:    context,
            csvHeaders: result.headers,
            csvRows:    result.rows
        )
    }

    /// Imports a Romanian bank-statement PDF (BRD / BCR REF-line format).
    func importRomanianBankPDF(url: URL, context: ModelContext) async -> ImportOutcome {
        let candidates = RomanianBankPDFParser(tint: tint).parse(url: url)
        return await finalize(candidates: candidates, context: context, csvHeaders: [], csvRows: [])
    }

    /// Imports a Wise (or similar) international bank-statement PDF.
    func importWisePDF(url: URL, context: ModelContext) async -> ImportOutcome {
        let rates      = await exchangeService.fetchRates() ?? [:]
        let candidates = WisePDFParser(tint: tint).parse(url: url, exchangeRates: rates)
        return await finalize(candidates: candidates, context: context, csvHeaders: [], csvRows: [])
    }

    // MARK: – Shared Finalization Pipeline

    /// Deduplicates candidates, splits them into auto-saved and pending
    /// groups, and inserts the auto-saved ones into SwiftData.
    private func finalize(
        candidates: [Transaction],
        context:    ModelContext,
        csvHeaders: [CSVHeader],
        csvRows:    [CSVRow]
    ) async -> ImportOutcome {
        let existing       = fetchAllTransactions(context: context)
        var deduplicator   = TransactionDeduplicator(existingTransactions: existing)

        let allStores      = await shopViewModel.fetchAllStores()
        let storeDict      = Dictionary(
            uniqueKeysWithValues: allStores.map { ($0.title, $0) }
        )

        var pending      = [Transaction]()
        var insertedCount = 0

        for transaction in candidates {
            guard deduplicator.isNew(transaction) else { continue }

            if let store = storeDict[transaction.title] {
                transaction.shopCategory = store.category
                context.insert(transaction)
                insertedCount += 1
            } else {
                pending.append(transaction)
            }
        }

        return ImportOutcome(
            insertedCount:             insertedCount,
            pendingCategoryAssignment: pending,
            csvHeaders:                csvHeaders,
            csvRows:                   csvRows
        )
    }

    // MARK: – SwiftData Helper

    private func fetchAllTransactions(context: ModelContext) -> [Transaction] {
        (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
    }
}
