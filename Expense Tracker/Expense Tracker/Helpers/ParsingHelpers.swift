//
//  ParsingHelpers.swift
//  Expense Tracker
//
//  Pure, stateless utilities shared by all parsers.
//  Owns: date-string → Date conversion, first-decimal-number extraction.
//

import Foundation

enum ParsingHelpers {

    // MARK: – Date Conversion

    /// Tries a ranked list of date formats and returns the first match, or nil.
    /// A single, authoritative implementation replaces the three inline copies
    /// that previously lived in CSVViewModel.
    static func convertToDate(dateString: String) -> Date? {
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd",
            "dd/MM/yyyy",
            "MMM d yyyy",
            "MMM d, yyyy"
        ]

        let formatter = DateFormatter()
        formatter.locale   = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Bucharest")

        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: dateString) {
                return date
            }
        }

        print("❌ Invalid date format for: \(dateString)")
        return nil
    }

    // MARK: – Number Extraction

    /// Returns the string representation of the first decimal number found in
    /// `text` (commas treated as thousands separators and stripped first).
    static func extractFirstNumber(from text: String) -> String? {
        let cleanedText = text.replacingOccurrences(of: ",", with: "")
        let pattern = #"\d+\.\d+"#

        guard
            let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(
                in: cleanedText,
                range: NSRange(cleanedText.startIndex..., in: cleanedText)
            ),
            let range = Range(match.range, in: cleanedText)
        else { return nil }

        return String(cleanedText[range])
    }
}
