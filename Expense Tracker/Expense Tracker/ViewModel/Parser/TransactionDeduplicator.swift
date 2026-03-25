//
//  TransactionDeduplicator.swift
//  Expense Tracker
//
//  Owns: deciding whether a candidate Transaction is a duplicate of one
//  already in the database (or already seen in the current import batch).
//
//  The original CSVViewModel re-implemented this same set-based approach in
//  three different methods. A single, mutable value type is now the only
//  source of truth for what counts as a duplicate — including the
//  intentional exemptions for Exchanged / Transfer / BudapestGO entries.
//

import Foundation

struct TransactionDeduplicator {

    // MARK: – State

    private var seenKeys: Set<TransactionKey>

    // MARK: – Initialisation

    /// Seeds the deduplicator from transactions already stored in SwiftData.
    init(existingTransactions: [Transaction]) {
        seenKeys = Set(existingTransactions.map { TransactionKey(from: $0) })
    }

    // MARK: – Public API

    /// Returns `true` if `transaction` has **not** been seen before and
    /// records it so that subsequent calls for the same transaction return
    /// `false`.
    ///
    /// Certain transaction titles are exempt from deduplication and always
    /// return `true` (Exchanged, Transfer, BudapestGO prefixes).
    mutating func isNew(_ transaction: Transaction) -> Bool {
        let key = TransactionKey(from: transaction)

        let isExempt = key.title.hasPrefix("Exchanged")
                    || key.title.hasPrefix("Transfer")
                    || key.title.hasPrefix("BudapestGO")

        if !isExempt && seenKeys.contains(key) {
            print("🟡 Duplicate skipped: \(transaction.title)")
            return false
        }

        seenKeys.insert(key)
        return true
    }
}

// MARK: – TransactionKey convenience initialiser

private extension TransactionKey {
    init(from transaction: Transaction) {
        self.init(
            title:    transaction.title,
            amount:   transaction.amount,
            date:     transaction.dateAdded,
            category: transaction.category
        )
    }
}
