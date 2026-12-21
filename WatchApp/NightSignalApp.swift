import SwiftUI

@main
struct NightSignalApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = NightStore()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                LastNightView(store: store)
            }
            .preferredColorScheme(.dark)
            .task(id: scenePhase) {
                if scenePhase == .active { await store.refresh() }
            }
        }
    }
}

struct LastNightView: View {
    let store: NightStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                heading
                if let report = store.reports.first {
                    NightSummaryCard(store: store, day: report.day)
                    NavigationLink {
                        NightDetailsView(store: store, day: report.day)
                    } label: { RouteRow(label: "Night details", icon: "moon.stars") }
                    .buttonStyle(.plain)
                } else if store.isRefreshing || (store.requestedAccess && !store.hasRefreshed) {
                    ProgressView("Reading Health data").padding(.vertical, 10)
                } else {
                    empty
                }
                if let error = store.error, !store.isSampleMode {
                    Text(error).font(.caption2).foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 10)
        }
        .refreshable { await store.refresh(full: true) }
        .nightScreen()
    }

    private var heading: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Today").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                if store.isSampleMode {
                    Text("Demo").font(.caption2.weight(.semibold)).foregroundStyle(Palette.mint)
                        .accessibilityLabel("Sample data")
                } else if let report = store.reports.first {
                    Text(report.day == store.today ? Display.day(report.day) : "Latest · \(Display.shortDay(report.day.date))")
                        .font(.caption2).foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 2)
            if !store.reports.isEmpty {
                NavigationLink {
                    HistoryView(store: store)
                } label: {
                    Image(systemName: "calendar")
                        .foregroundStyle(Palette.mint)
                        .frame(width: 37, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("History and trends")
            }
            NavigationLink {
                SettingsView(store: store)
            } label: {
                Image(systemName: "gearshape")
                    .font(.body.weight(.medium)).foregroundStyle(Palette.muted)
                    .frame(width: 37, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "moon.stars").font(.title3).foregroundStyle(Palette.violet).accessibilityHidden(true)
            Text(store.requestedAccess ? "No sleep readings" : "Connect Apple Health").font(.headline)
            Text(store.requestedAccess ? "Check Health access and make sure Track Sleep is on."
                 : "Read the sleep and vitals already recorded by your watch.")
                .font(.caption2).foregroundStyle(Palette.muted)
            if store.requestedAccess {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await store.refresh(full: true) } }
                    .font(.caption)
            } else {
                Button("Connect Health", systemImage: "heart") { Task { await store.connect() } }
                    .font(.caption)
            }
            Button("Preview sample data") { store.startSampleMode() }.font(.caption2)
        }
        .nightCard()
    }
}

struct SettingsView: View {
    let store: NightStore
    @State private var confirmingReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if store.isSampleMode {
                    Button("Exit sample data") { store.stopSampleMode() }
                } else {
                    NavigationLink {
                        SleepGoalsView(store: store)
                    } label: { RouteRow(label: "Sleep goals", icon: "target") }
                    .buttonStyle(.plain)
                    Button(store.requestedAccess ? "Review Health access" : "Connect Health") {
                        Task { await store.connect() }
                    }
                    if store.requestedAccess {
                        Text("To change permissions, open Health on your iPhone. Tap your profile, then Apps under Privacy, then Night Signal.")
                            .font(.caption2).foregroundStyle(Palette.muted)
                        Button("Refresh Health data", systemImage: "arrow.clockwise") {
                            Task { await store.refresh(full: true) }
                        }
                        Button("Clear app history", role: .destructive) { confirmingReset = true }
                            .disabled(store.isRefreshing)
                        if store.canRestoreHistory {
                            Button("Reimport Health history") { Task { await store.restoreHistory() } }
                                .disabled(store.isRefreshing)
                        }
                    }
                    Button("Preview sample data") { store.startSampleMode() }.disabled(store.isRefreshing)
                }
                NavigationLink {
                    ResearchSourcesView()
                } label: { RouteRow(label: "Research sources", icon: "book") }
                .buttonStyle(.plain)
                if let error = store.error, !store.isSampleMode {
                    Text(error).font(.caption2).foregroundStyle(Palette.muted)
                }
            }
            .font(.caption)
            .padding(.horizontal, 7)
        }
        .navigationTitle("Settings")
        .nightScreen()
        .confirmationDialog("Clear app history?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { Task { await store.resetHistory() } }
        } message: {
            Text("Starts a new history with future nights. Apple Health keeps its records.")
        }
    }
}
