import SwiftUI
import SwiftCSV
import SwiftData
import PDFKit
import Foundation

// MARK: - File Importer

class FileImporter {
    func importFile(url: URL, context: ModelContext, viewModel: TransactionViewModel) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "csv":
            CSVParser().parseFile(url: url, context: context, viewModel: viewModel)
        case "pdf":
            Task {
                if url.lastPathComponent.lowercased().contains("martie") &&
                   url.lastPathComponent.lowercased().contains("iunie 2025") {
                    await PDFParser().parseBankPDF(url: url, context: context, viewModel: viewModel)
                } else {
                    await PDFParser().parseGenericPDF(url: url, context: context, viewModel: viewModel)
                }
            }
        default:
            print("Unsupported file type: \(ext)")
        }
    }
}

// MARK: - CSV Parser

class CSVParser {
    func parseFile(url: URL, context: ModelContext, viewModel: TransactionViewModel) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            Task { @MainActor in
                viewModel.content = content
            }

            let exchangeService = ExchangeRateService()
            let lines = content.components(separatedBy: .newlines)
            let needsRates = lines.dropFirst().contains { line in
                line.components(separatedBy: ",").count > 7 &&
                line.components(separatedBy: ",")[7].trimmingCharacters(in: .whitespacesAndNewlines)
                != Locale.current.currency?.identifier
            }

            if needsRates {
                Task {
                    let rates = await exchangeService.fetchAllExchangeRatesForLocalCurrency()
                    await parseCSVContent(content, exchangeRates: rates ?? [:], context: context, viewModel: viewModel)
                }
            } else {
                Task { await parseCSVContent(content, exchangeRates: [:], context: context, viewModel: viewModel) }
            }

        } catch {
            print("Failed to read CSV file: \(error)")
        }
    }

    @MainActor
    private func parseCSVContent(_ content: String, exchangeRates: [String: Double], context: ModelContext, viewModel: TransactionViewModel) async {
        do {
            let data = try EnumeratedCSV(string: content, loadColumns: false)
            viewModel.headers = CSVHeader.createHeaders(data: data.header)
            viewModel.rows = data.rows.map { CSVRow(cells: $0.map { CSVCell(content: $0) }) }

            let repo = TransactionRepository()
            await repo.saveTransactionsFromCSV(rows: viewModel.rows, exchangeRates: exchangeRates, context: context, viewModel: viewModel)

        } catch {
            print("Error parsing CSV: \(error)")
        }
    }
}

// MARK: - PDF Parser

class PDFParser {
    private let shopViewModel = ShopCategoryViewModel()
    private let exchangeService = ExchangeRateService()

    func parseBankPDF(url: URL, context: ModelContext, viewModel: TransactionViewModel) async {
        guard let doc = PDFDocument(url: url) else { return }

        var transactions: [Transaction] = []

        // Simplified logic: iterate pages and extract transactions
        for i in 0..<doc.pageCount {
            guard let pageText = doc.page(at: i)?.string else { continue }

            let pageTransactions: [Transaction] = await MainActor.run {
                parseBankPageText(pageText, tint: viewModel.tint)
            }

            transactions.append(contentsOf: pageTransactions)
        }

        await saveTransactions(transactions, context: context, viewModel: viewModel)
    }

    func parseGenericPDF(url: URL, context: ModelContext, viewModel: TransactionViewModel) async {
        guard let doc = PDFDocument(url: url) else { return }

        let rates = await exchangeService.fetchAllExchangeRatesForLocalCurrency()
        var transactions: [Transaction] = []

        for i in 0..<doc.pageCount {
            guard let pageText = doc.page(at: i)?.string else { continue }

            let pageTransactions: [Transaction] = await MainActor.run {
                parseBankPageText(pageText, tint: viewModel.tint)
            }

            transactions.append(contentsOf: pageTransactions)
        }

        await saveTransactions(transactions, context: context, viewModel: viewModel)
    }

    private func saveTransactions(_ transactions: [Transaction], context: ModelContext, viewModel: TransactionViewModel) async {
        let repo = TransactionRepository()
        await repo.saveTransactions(transactions: transactions, context: context, viewModel: viewModel)
    }

    // Placeholder parsing functions (extract logic from your existing code)
    private func parseBankPageText(_ text: String, tint: TintColor) -> [Transaction] { return [] }
    private func parseGenericPageText(_ text: String, rates: [String: Double], tint: TintColor) -> [Transaction] { return [] }
}

// MARK: - Exchange Rate Service

class ExchangeRateService {
    func fetchAllExchangeRatesForLocalCurrency() async -> [String: Double]? {
        // fetch from API or local cache
        return ["USD": 4.5, "EUR": 4.9]
    }

    func convert(amount: Double, from currency: String, rates: [String: Double]) -> Double {
        if currency == Locale.current.currency?.identifier { return amount }
        if let rate = rates[currency] { return amount / rate }
        return amount
    }
}

// MARK: - Transaction Repository

class TransactionRepository {
    func saveTransactionsFromCSV(
        rows: [CSVRow],
        exchangeRates: [String: Double],
        context: ModelContext,
        viewModel: TransactionViewModel
    ) async {
        print("Starting CSV import... total rows: \(rows.count)")

        let existingTransactions = fetchAllTransactions(context: context)
        var transactionSet = Set(existingTransactions.map { TransactionKey(title: $0.title, amount: $0.amount, date: $0.dateAdded, category: $0.category) })
        
        let shopViewModel = ShopCategoryViewModel()
        let allStores = await shopViewModel.fetchAllStores()
        let storeDict = Dictionary(uniqueKeysWithValues: allStores.map { ($0.title, $0) })

        var transactionsToDisplay: [Transaction] = []

        for row in rows {
            guard row.cells.count > 6 else { continue }

            let title = row.cells[4].content
            let originalAmount = Double(row.cells[5].content) ?? 0.0
            let fee = Double(row.cells[6].content) ?? 0.0
            let currency = row.cells[7].content

            // Determine category based on original signed amount
            let category: Category = originalAmount < 0 ? .expense : .income

            // Calculate final amount (positive for display/storage)
            var amount = abs(originalAmount) + fee

            // Apply exchange rate if needed
            if let rate = exchangeRates[currency] {
                amount /= rate
            }

            // Convert date
            let date: Date = await MainActor.run {
                TransactionViewModel.convertStaticDate(row.cells[3].content) ?? Date()
            }

            let transactionKey = TransactionKey(title: title, amount: amount, date: date, category: category.rawValue)
            if transactionSet.contains(transactionKey) {
                print("Skipping duplicate transaction: \(title) \(amount)")
                continue
            }

            let blueTint = tints.first { $0.color.lowercased() == "blue" } ?? tints.first!
            let transaction = Transaction(
                title: title,
                remarks: "",
                amount: amount,
                dateAdded: date,
                category: category,
                shopCategory: "",
                tintColor: blueTint,
                originalAmount: originalAmount,
                originalCurrency: currency
            )

            if let store = storeDict[title] {
                transaction.shopCategory = store.category
                context.insert(transaction)
                print("Inserted transaction into context with store: \(title) -> \(store.category)")
            } else {
                transactionsToDisplay.append(transaction)
                print("Pending category assignment: \(title) -> \(category.rawValue)")
            }

            transactionSet.insert(transactionKey)
        }

        await MainActor.run {
            viewModel.transactions = transactionsToDisplay
            viewModel.isCategoryPickerPresented = !transactionsToDisplay.isEmpty
            print("CSV import finished. Pending category assignments: \(transactionsToDisplay.count)")
        }
    }

    func saveTransactions(transactions: [Transaction], context: ModelContext, viewModel: TransactionViewModel) async {
        var uniqueShops: [String: Shop] = [:]

        for transaction in transactions {
            guard !transaction.shopCategory.isEmpty else { continue }
            context.insert(transaction)
            if uniqueShops[transaction.title] == nil {
                uniqueShops[transaction.title] = Shop(title: transaction.title, category: transaction.shopCategory)
            }
        }

        let shopViewModel = ShopCategoryViewModel()
        Task { await shopViewModel.saveShopsToDatabase(Set(uniqueShops.values)) }

        await MainActor.run {
            viewModel.transactions.append(contentsOf: transactions.filter { $0.shopCategory.isEmpty })
            viewModel.isCategoryPickerPresented = !viewModel.transactions.isEmpty
        }
    }

    func fetchAllTransactions(context: ModelContext) -> [Transaction] {
        let fetchDescriptor = FetchDescriptor<Transaction>()
        return (try? context.fetch(fetchDescriptor)) ?? []
    }
}

// MARK: - Transaction ViewModel

@MainActor
class TransactionViewModel: ObservableObject {
    @Published var content: String = ""
    @Published var headers: [CSVHeader] = []
    @Published var rows: [CSVRow] = []
    @Published var transactions: [Transaction] = []
    @Published var selectedTransaction: Transaction? = nil
    @Published var isCategoryPickerPresented: Bool = false
    @Published var categoryToAssign: Category? = nil
    @Published var shopViewModel = ShopCategoryViewModel()
    @Published var tint: TintColor = tints.randomElement()!

    func selectCategoryForTransaction(transaction: Transaction, category: String) {
        if let index = transactions.firstIndex(where: { $0.id == transaction.id }) {
            transactions[index].shopCategory = category
        }
    }

    static func convertStaticDate(_ dateString: String) -> Date? {
        let formats = ["yyyy-MM-dd HH:mm:ss","yyyy-MM-dd","dd/MM/yyyy","MMM d yyyy","MMM d, yyyy"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Bucharest")
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: dateString) { return date }
        }
        return nil
    }
}
