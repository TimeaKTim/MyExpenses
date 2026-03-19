import SwiftUI

struct ContentView: View {
    /// Intro Visibility Status
    @AppStorage("isFirstTime") private var isFirstTime: Bool = true
    /// App Lock Properties
    @AppStorage("isAppLockEnabled") private var isAppLockEnabled: Bool = false
    @AppStorage("lockWhenAppGoesBackground") private var lockWhenAppGoesBackground: Bool = false
    /// Active Tab
    @State private var activeTab: Tab = .recents
    
    /// Shared Transaction ViewModel
    @StateObject private var csvViewModel = TransactionViewModel()
    
    var body: some View {
        LockView(
            lockType: .biometric,
            lockPin: "",
            isEnabled: isAppLockEnabled,
            lockWhenAppGoesToBackground: lockWhenAppGoesBackground
        ) {
            TabView(selection: $activeTab) {
                Recents(csvViewModel: csvViewModel)
                    .tag(Tab.recents)
                    .tabItem { Tab.recents.tabContent }
                
                Search() // pass same viewModel if needed
                    .tag(Tab.search)
                    .tabItem { Tab.search.tabContent }
                
                Maps()
                    .tag(Tab.maps)
                    .tabItem { Tab.maps.tabContent }
                
                Graphs()
                    .tag(Tab.charts)
                    .tabItem { Tab.charts.tabContent }
                
                Settings()
                    .tag(Tab.settings)
                    .tabItem { Tab.settings.tabContent }
            }
            .tint(appTint)
            .sheet(isPresented: $isFirstTime) {
                IntroScreen()
                    .interactiveDismissDisabled()
            }
        }
    }
}

#Preview {
    ContentView()
}
