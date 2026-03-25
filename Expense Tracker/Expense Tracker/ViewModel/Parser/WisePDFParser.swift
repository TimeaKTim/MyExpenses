//
//  WisePDFParser.swift
//  Expense Tracker
//
//  Owns: extracting Transactions from Wise (and similarly formatted
//  international) bank-statement PDFs that use month-name date headers and
//  "To:" / "From:" direction lines.
//
//  No networking, no database access, no UI state.
//  Accepts pre-fetched exchange rates so it can be called without a network
//  round-trip when the document currency matches the local currency.
//

import Foundation
import PDFKit

struct WisePDFParser {

    private let tint: TintColor

    init(tint: TintColor = tints.randomElement()!) {
        self.tint = tint
    }

    // MARK: – Public API

    /// Parses every page of the PDF at `url` and returns a raw list of
    /// Transactions.  Deduplication and database insertion are the
    /// responsibility of the caller (TransactionImportService).
    ///
    /// - Parameter exchangeRates: Rates keyed by ISO currency code relative
    ///   to the device locale currency.  Pass `[:]` when all amounts are
    ///   already in the local currency.
    func parse(url: URL, exchangeRates: [String: Double]) -> [Transaction] {
        guard let document = PDFDocument(url: url) else { return [] }

        // These regexes are stable and can safely be force-unwrapped.
        let dateRegex     = try! NSRegularExpression(
            pattern: #"^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2},\s+\d{4}"#
        )
        let fromToRegex   = try! NSRegularExpression(pattern: #"^(To|From):"#)
        let amountRegex   = try! NSRegularExpression(
            pattern: #"(\d{1,3}(,\d{3})*(\.\d+)?\s*\w{3})\s+(\d{1,3}(,\d{3})*(\.\d+)?\s*\w{3})"#
        )
        let currencyRegex = try! NSRegularExpression(pattern: #"\b([A-Z]{3}) Statement\b"#)
        let numberRegex   = try! NSRegularExpression(pattern: #"\d{1,3}(,\d{3})*(\.\d+)?"#)

        let localCurrency = Locale.current.currency?.identifier ?? "RON"

        // Per-document state
        var currentCurrency = ""

        // Per-page state (reset each page)
        var currentDate:     Date?    = nil
        var currentTitle:    String   = ""
        var currentAmount:   Double   = 0.0
        var currentRemarks:  String   = ""
        var currentCategory: Category = .expense

        var results: [Transaction] = []

        for pageIndex in 0..<document.pageCount {
            // Reset per-page accumulators
            currentTitle   = ""
            currentAmount  = 0.0
            currentRemarks = ""

            guard let page = document.page(at: pageIndex),
                  let text = page.string else { continue }

            for line in text.components(separatedBy: .newlines) {
                let lineRange = NSRange(location: 0, length: line.utf16.count)

                // ── Currency declaration ("EUR Statement", "USD Statement") ──
                if currencyRegex.firstMatch(in: line, range: lineRange) != nil {
                    currentCurrency = line.components(separatedBy: " ").first ?? ""
                }

                // ── Date / amount / title line ────────────────────────────
                if dateRegex.firstMatch(in: line, range: lineRange) != nil {
                    let parts        = line.components(separatedBy: " ")
                    let dateParts    = parts.prefix(3).map { $0.replacingOccurrences(of: ",", with: "") }
                    currentDate      = ParsingHelpers.convertToDate(dateString: dateParts.joined(separator: " "))

                    let remaining    = parts.dropFirst(3).joined(separator: " ")

                    if let numStr  = ParsingHelpers.extractFirstNumber(from: remaining),
                       let amount  = Double(numStr) {
                        currentAmount = convertedAmount(
                            amount:   amount,
                            currency: currentCurrency,
                            local:    localCurrency,
                            rates:    exchangeRates
                        )

                        // Title = everything before the first number
                        if let match = numberRegex.firstMatch(
                            in: remaining,
                            range: NSRange(remaining.startIndex..., in: remaining)
                        ), let matchRange = Range(match.range, in: remaining) {
                            currentTitle = String(remaining[..<matchRange.lowerBound])
                                .trimmingCharacters(in: .whitespaces)
                        } else {
                            currentTitle = remaining
                        }
                    }

                    // Fallback: "Reference:" style line
                    if currentTitle.isEmpty,
                       let refRange = remaining.range(of: "Reference:") {
                        currentTitle = String(remaining[..<refRange.lowerBound])
                            .trimmingCharacters(in: .whitespaces)
                    }

                // ── Direction line ("To: Merchant" / "From: Sender") ──────
                } else if fromToRegex.firstMatch(in: line, range: lineRange) != nil {
                    currentRemarks  = line
                        .replacingOccurrences(of: "To:",   with: "")
                        .replacingOccurrences(of: "From:", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    currentCategory = line.hasPrefix("To:") ? .expense : .income

                // ── Amount fallback line (rare) ────────────────────────────
                } else if amountRegex.firstMatch(in: line, range: lineRange) != nil
                            && currentAmount == 0.0
                            && !currentTitle.isEmpty {
                    if let match = amountRegex.firstMatch(in: line, range: lineRange) {
                        let raw     = (line as NSString).substring(with: match.range(at: 1))
                        let cleaned = raw.components(separatedBy: " ").first?
                            .replacingOccurrences(of: ",", with: "") ?? ""
                        currentAmount = Double(cleaned) ?? 0.0
                    }
                }

                // Wise labels currency-exchange transactions as "Exchanged …"
                if currentTitle.hasPrefix("Exchanged") { currentRemarks = "-" }

                // ── Flush when we have enough to build a transaction ──────
                if currentAmount != 0.0, !currentTitle.isEmpty, let date = currentDate {
                    results.append(Transaction(
                        title:            currentTitle,
                        remarks:          currentRemarks,
                        amount:           currentAmount,
                        dateAdded:        date,
                        category:         currentCategory,
                        shopCategory:     "",
                        tintColor:        tint,
                        originalAmount:   currentAmount,
                        originalCurrency: "RON"
                    ))

                    currentDate    = nil
                    currentTitle   = ""
                    currentAmount  = 0.0
                    currentRemarks = ""
                }
            }
        }

        return results
    }

    // MARK: – Helpers

    private func convertedAmount(
        amount:   Double,
        currency: String,
        local:    String,
        rates:    [String: Double]
    ) -> Double {
        guard currency != local else { return amount }
        if let rate = rates[currency] {
            return amount / rate
        }
        print("⚠️ Missing exchange rate for: \(currency)")
        return amount
    }
}
