//
//  RomanianBankPDFParser.swift
//  Expense Tracker
//
//  Owns: extracting Transactions from Romanian bank-statement PDFs that use
//  the "REF / date-line" layout (e.g. BRD, BCR March–June 2025 format).
//
//  No networking, no database access, no UI state.
//  All amounts are assumed to be in RON.
//

import Foundation
import PDFKit

struct RomanianBankPDFParser {

    private let tint: TintColor

    init(tint: TintColor = tints.randomElement()!) {
        self.tint = tint
    }

    // MARK: – Public API

    /// Parses every page of the PDF at `url` and returns a raw list of
    /// Transactions.  Deduplication and database insertion are the
    /// responsibility of the caller (TransactionImportService).
    func parse(url: URL) -> [Transaction] {
        guard let document = PDFDocument(url: url) else { return [] }

        let datePattern     = #"^\d{2}/\d{2}/\d{4}"#
        let numberOnlyPattern = #"^\s*\d{1,3}(,\d{3})*(\.\d+)?\s*$"#

        guard
            let dateRegex       = try? NSRegularExpression(pattern: datePattern),
            let numberOnlyRegex = try? NSRegularExpression(pattern: numberOnlyPattern)
        else { return [] }

        var currentAmount:   Double   = 0.0
        var currentTitle:    String   = ""
        var currentCategory: Category = .expense
        var currentDate:     Date     = .now
        var hasTitle:        Bool     = false
        var refCounter:      Int?     = nil
        var results:         [Transaction] = []

        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex),
                  let text = page.string else { continue }

            var collectNextLine = false

            for line in text.components(separatedBy: .newlines) {
                // Flush a complete transaction before processing the next line
                if currentDate != .now && !currentTitle.isEmpty && currentAmount != 0.0 {
                    results.append(makeTransaction(
                        title:    stripped(posPrefix: currentTitle),
                        amount:   currentAmount,
                        date:     currentDate,
                        category: currentCategory
                    ))
                    currentTitle  = ""
                    currentAmount = 0.0
                    hasTitle      = false
                }

                let range = NSRange(location: 0, length: line.utf16.count)

                // ── REF block ───────────────────────────────────────────
                if line.uppercased().hasPrefix("REF") {
                    refCounter = 3
                    continue
                }

                if var count = refCounter {
                    count -= 1
                    refCounter = count

                    if count == 2 {
                        // Amount line inside a REF block
                        if numberOnlyRegex.firstMatch(in: line, options: [], range: range) != nil {
                            let cleaned = line
                                .trimmingCharacters(in: .whitespaces)
                                .replacingOccurrences(of: ",", with: "")
                            if currentAmount == 0.0, let amount = Double(cleaned) {
                                currentAmount = amount
                            }
                        }
                    }

                    if count == 0 {
                        if !line.contains("SOLD FINAL ZI") && currentTitle.isEmpty {
                            currentTitle = line
                            hasTitle     = true
                        }
                        refCounter = nil
                    }
                    continue
                }

                // ── Date line ───────────────────────────────────────────
                let isDateLine = dateRegex.firstMatch(in: line, options: [], range: range) != nil
                if isDateLine {
                    guard !line.contains("RULAJ ZI"),
                          !line.contains("RULAJ TOTAL CONT") else { continue }

                    let components = line
                        .trimmingCharacters(in: .whitespaces)
                        .components(separatedBy: " ")

                    if let dateString = components.first {
                        let formatter       = DateFormatter()
                        formatter.dateFormat = "dd/MM/yyyy"
                        formatter.locale    = Locale(identifier: "en_US_POSIX")

                        if let date = formatter.date(from: dateString) {
                            currentDate = date
                            if components.count > 1 {
                                let title     = components.dropFirst().joined(separator: " ")
                                if currentTitle.isEmpty { currentTitle = title }
                                let firstWord = components.dropFirst().first?.lowercased() ?? ""
                                currentCategory = (firstWord.hasPrefix("comision") ||
                                                   firstWord.hasPrefix("plata"))
                                                  ? .expense : .income
                            }
                        } else {
                            print("⚠️ Could not parse date: \(dateString)")
                        }
                    }

                    collectNextLine = true
                    continue
                }

                // ── Collect the title line following a date ──────────────
                if collectNextLine && !hasTitle {
                    currentTitle    = line
                    collectNextLine = false
                }
            }
        }

        return results
    }

    // MARK: – Helpers

    private func makeTransaction(
        title:    String,
        amount:   Double,
        date:     Date,
        category: Category
    ) -> Transaction {
        Transaction(
            title:            title,
            remarks:          "",
            amount:           amount,
            dateAdded:        date,
            category:         category,
            shopCategory:     "",
            tintColor:        tint,
            originalAmount:   amount,
            originalCurrency: "RON"
        )
    }

    /// Removes the "POS/EPOS DD/MM/YYYY … TID:… " prefix that the bank
    /// prepends to merchant names.
    private func stripped(posPrefix title: String) -> String {
        let pattern = #"^(POS|EPOS) \d{2}/\d{2}/\d{4} .*?TID[: ]\S+\s*"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: []),
            let match = regex.firstMatch(
                in: title,
                options: [],
                range: NSRange(location: 0, length: title.utf16.count)
            ),
            let swiftRange = Range(match.range, in: title)
        else { return title }

        return title
            .replacingCharacters(in: swiftRange, with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
