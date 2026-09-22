import SwiftUI

struct MainTabView: View {
    // Must match a tab that actually exists — see the commented-out `.routes` tab below.
    @State private var selection: Tab = .explore

    enum Tab {
        case explore, map, routes, tips, profile
    }

    /// How many times each tab has been tapped while already selected.
    @State private var reselect: [Tab: Int] = [:]

    /// `onChange(of: selection)` never hears a tap on the tab you are already
    /// on — the value does not change. The binding's setter does: TabView calls
    /// it with the same value, and that repeat is the signal to go back to the
    /// top of the tab.
    private var tabSelection: Binding<Tab> {
        Binding(
            get: { selection },
            set: { tapped in
                if tapped == selection {
                    reselect[tapped, default: 0] += 1
                    Analytics.track(.tabReselected, ["tab": String(describing: tapped)])
                }
                selection = tapped
            }
        )
    }

    var body: some View {
        TabView(selection: tabSelection) {
            ExploreView()
                .environment(\.tabReselect, reselect[.explore, default: 0])
                .tabItem {
                    Image(systemName: "house")
                    Text("Explore")
                }
                .tag(Tab.explore)

            MapScreenView()
                .environment(\.tabReselect, reselect[.map, default: 0])
                .tabItem {
                    Image(systemName: "map")
                    Text("Map")
                }
                .tag(Tab.map)


//            RoutesListView()
//                .tabItem {
//                    Image(systemName: "list.bullet")
//                    Text("Routes")
//                }
//                .tag(Tab.routes)

            TipsView()
                .environment(\.tabReselect, reselect[.tips, default: 0])
                .tabItem {
                    Image(systemName: "lightbulb")
                    Text("Tips")
                }
                .tag(Tab.tips)

            ProfileView()
                .environment(\.tabReselect, reselect[.profile, default: 0])
                .tabItem {
                    Image(systemName: "person")
                    Text("Profile")
                }
                .tag(Tab.profile)
        }
        .onChange(of: selection) { _, newTab in
            Analytics.track(.tabSwitched, ["tab": String(describing: newTab)])
        }
    }
}

struct MainTabView_Previews: PreviewProvider {
    static var previews: some View {
        MainTabView()
    }
}
