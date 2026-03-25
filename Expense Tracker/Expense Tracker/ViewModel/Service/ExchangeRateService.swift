//
//  ExchangeRateService.swift
//  Expense Tracker
//
//  Owns: fetching live exchange rates from the ExchangeRate-API.
//
//  Replaces the free function `fetchAllExchangeRatesForLocalCurrency()` in
//  ExchangeViewModel.swift with a proper actor that can be injected,
//  mocked in tests, and extended (e.g. with caching) without touching
//  any parsing or UI code.
//

import Foundation

actor ExchangeRateService {

    // MARK: – Singleton

    static let shared = ExchangeRateService()

    // MARK: – Configuration

    private let apiKey = "17f78f3524eba2abff3ab8b6"

    // MARK: – Public API

    /// Fetches all conversion rates relative to `baseCurrency`.
    /// Falls back to the device locale currency when `baseCurrency` is nil.
    /// Returns nil on network or parse failure.
    func fetchRates(basedOn baseCurrency: String? = nil) async -> [String: Double]? {
        let currency  = baseCurrency ?? Locale.current.currency?.identifier ?? "RON"
        let urlString = "https://v6.exchangerate-api.com/v6/\(apiKey)/latest/\(currency)"

        guard let url = URL(string: urlString) else { return nil }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let json  = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rates = json["conversion_rates"] as? [String: Double] {
                return rates
            }
            print("❌ Invalid exchange rate response format")
            return nil
        } catch {
            print("❌ Exchange rate fetch error: \(error.localizedDescription)")
            return nil
        }
    }
}
