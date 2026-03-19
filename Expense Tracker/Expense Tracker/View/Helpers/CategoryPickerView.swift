import SwiftUI
import SwiftData

struct CategoryPickerView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject var viewModel: TransactionViewModel
    @StateObject private var shopCategoryViewModel = ShopCategoryViewModel()
    
    @State private var selectedCategories: [String: String] = [:]

    var body: some View {
        VStack {
            Text("Select Category for Transactions")
                .font(.title)
                .padding()

            List(viewModel.transactions, id: \.id) { transaction in
                HStack {
                    Text(transaction.title)
                        .frame(width: 200, alignment: .leading)

                    if shopCategoryViewModel.categories.isEmpty {
                        Text("Loading categories...")
                            .foregroundColor(.gray)
                    } else {
                        Picker(
                            "",
                            selection: Binding(
                                get: { selectedCategories[transaction.title] ?? "" },
                                set: { newValue in
                                    // unwrap optional safely
                                    let safeValue = newValue
                                    selectedCategories[transaction.title] = safeValue

                                    // update view model on MainActor
                                    Task { @MainActor in
                                        viewModel.selectCategoryForTransaction(transaction: transaction, category: safeValue)
                                    }
                                }
                            )
                        ) {
                            Text("").tag("")
                            ForEach(shopCategoryViewModel.categories, id: \.id) { category in
                                Text(category.name).tag(category.name)
                            }
                        }
                        .pickerStyle(MenuPickerStyle())
                    }
                }
            }
            .onAppear {
                shopCategoryViewModel.fetchCategories()
            }

            HStack {
                Button("Save") {
                    saveTransactionsWithCategories()
                }
                .padding()
                .background(Color.green)
                .foregroundColor(.white)
                .cornerRadius(10)

                Button("Close") {
                    Task { @MainActor in
                        viewModel.isCategoryPickerPresented = false
                    }
                }
                .padding()
                .background(Color.gray)
                .foregroundColor(.white)
                .cornerRadius(10)
            }
            .padding()
        }
        .padding()
    }

    private func saveTransactionsWithCategories() {
        Task { @MainActor in
            for transaction in viewModel.transactions {
                if let categoryName = selectedCategories[transaction.title] {
                    viewModel.selectCategoryForTransaction(transaction: transaction, category: categoryName)
                }
            }

            // Save transactions via repository
            await TransactionRepository().saveTransactions(
                transactions: viewModel.transactions,
                context: context,
                viewModel: viewModel
            )

            viewModel.isCategoryPickerPresented = false
        }
    }
}
