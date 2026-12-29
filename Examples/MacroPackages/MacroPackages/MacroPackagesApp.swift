import ComposableArchitecture
import SwiftUI

@Reducer struct Counter {
    @ObservableState struct State: Equatable {
        var count = 0
    }

    enum Action {
        case plus, minus
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .plus: state.count += 1
            case .minus: state.count -= 1
            }
            return .none
        }
    }
}

@main
struct MacroPackagesApp: App {
    private let store = Store(initialState: Counter.State()) { Counter() }
    private let checks: [(name: String, passed: Bool)] = [
        ("Composable Architecture", composableArchitecture()),
        ("Database (SQLiteData and GRDB)", Checks.database()),
        ("Case Paths", Checks.casePaths()),
        ("Dependencies", Checks.dependencies()),
        ("Perception", Checks.perception()),
    ]

    private static func composableArchitecture() -> Bool {
        let store = Store(initialState: Counter.State(count: 4)) { Counter() }
        store.send(.plus)
        store.send(.plus)
        store.send(.minus)
        return store.count == 5
    }

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { check in
                        Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                    }
                }
                Section("Try it: the number should change") { CounterView(store: store) }
            }
        }
    }
}

struct CounterView: View {
    let store: StoreOf<Counter>

    var body: some View {
        HStack {
            Button("Less", systemImage: "minus.circle") { store.send(.minus) }
            Spacer()
            Text("\(store.count)").font(.title.monospacedDigit())
            Spacer()
            Button("More", systemImage: "plus.circle") { store.send(.plus) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.title)
    }
}
