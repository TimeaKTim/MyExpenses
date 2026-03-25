//
//  CSVImportParser.swift
//  Expense Tracker
//
//  Owns: turning a raw CSV string into an array of Transaction values.
//
//  No networking, no database access, no UI state. Accepts exchange rates
//  as a parameter so it stays pure and trivially testable.
//

import Foundation
import SwiftCSV

// MARK: – Result type

struct CSVParseResult {
    let headers:      [CSVHeader]
    let rows:         [CSVRow]
    let transactions: [Transaction]
}

// MARK: – Errors

enum CSVParseError: LocalizedError {
    case emptyHeader

    var errorDescription: String? {
        switch self {
        case .emptyHeader: return "CSV header is empty or malformed."
        }
    }
}

// MARK: – Parser

struct CSVImportParser {

    private let tint: TintColor

    init(tint: TintColor = tints.randomElement()!) {
        self.tint = tint
    }

    // MARK: – Public API

    /// Parses `content` into display rows and a flat `[Transaction]` list.
    ///
    /// - Parameters:
    ///   - content:       Raw CSV text.
    ///   - exchangeRates: Rates keyed by ISO currency code, relative to the
    ///                    device locale currency. Pass `[:]` when all rows
    ///                    share the local currency.
    func parse(content: String, exchangeRates: [String: Double]) throws -> CSVParseResult {
        let csv = try EnumeratedCSV(string: content, loadColumns: false)

        guard !csv.header.isEmpty else {
            throw CSVParseError.emptyHeader
        }

        let headers      = CSVHeader.createHeaders(data: csv.header)
        let rows         = csv.rows.map { CSVRow(cells: $0.map { CSVCell(content: $0) }) }
        let localCurrency = Locale.current.currency?.identifier ?? "RON"
        var transactions = [Transaction]()

        for row in rows {
            // Require at least 9 columns (index 8 = status)
            guard row.cells.count > 8 else {
                print("⚠️ Row has fewer columns than expected: \(row.cells)")
                continue
            }

            // Only import completed payments
            guard row.cells[8].content == "COMPLETED" else {
                print("Skipping non-completed payment")
                continue
            }

            let dateString = row.cells[3].content
            guard let date = ParsingHelpers.convertToDate(dateString: dateString) else {
                print("❌ Invalid date: \(dateString)")
                continue
            }

            let title         = row.cells[4].content
            let rawAmount     = Double(row.cells[5].content) ?? 0.0
            let fee           = Double(row.cells[6].content) ?? 0.0
            let currency      = row.cells[7].content
            let category: Category = rawAmount < 0 ? .expense : .income
            let originalAmount = abs(rawAmount) + fee

            var convertedAmount = originalAmount
            if currency != localCurrency {
                if let rate = exchangeRates[currency] {
                    convertedAmount /= rate
                } else {
                    print("⚠️ Missing exchange rate for: \(currency)")
                }
            }

            transactions.append(Transaction(
                title:            title,
                remarks:          "",
                amount:           convertedAmount,
                dateAdded:        date,
                category:         category,
                shopCategory:     "",
                tintColor:        tint,
                originalAmount:   originalAmount,
                originalCurrency: currency
            ))
        }

        return CSVParseResult(headers: headers, rows: rows, transactions: transactions)
    }
}
