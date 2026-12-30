//
//  SetupPart.swift
//  Role: a step of Edit > Undo that looks only at the parts of a room it changed (#1408). It runs while those are as it left them, so another
//        setting changed since neither stops it nor is lost.
//

import ShellUndo

/// One part of a room's setup, which a step takes back as a whole.
package nonisolated struct SetupPart<State> {
    let isSame: (State, State) -> Bool
    let take: (inout State, State) -> Void

    init<Value: Equatable>(_ path: WritableKeyPath<State, Value>) {
        isSame = { $0[keyPath: path] == $1[keyPath: path] }
        take = { $0[keyPath: path] = $1[keyPath: path] }
    }

    init(isSame: @escaping (State, State) -> Bool, take: @escaping (inout State, State) -> Void) {
        self.isSame = isSame
        self.take = take
    }
}

/// A setup whose parts stand apart from each other.
package nonisolated protocol PartedSetup {
    static var parts: [SetupPart<Self>] { get }
}

/// The parts a step changed, from one setup to the other.
package nonisolated struct PartsChange<State: PartedSetup>: UndoChange {
    private let parts: [SetupPart<State>]
    private let from: State
    private let to: State

    package init?(from: State, to: State) {
        parts = State.parts.filter { !$0.isSame(from, to) }
        guard !parts.isEmpty else { return nil }
        self.from = from
        self.to = to
    }

    package func applied(to state: State) -> State? {
        var new = state
        for part in parts {
            guard part.isSame(state, from) else { return nil }
            part.take(&new, to)
        }
        return new
    }
}
