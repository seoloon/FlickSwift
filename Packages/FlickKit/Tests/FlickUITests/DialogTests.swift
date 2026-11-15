import SwiftUI
import Testing
@testable import FlickUI

@MainActor @Suite struct DialogTests {
    private func presentation(_ id: String) -> DialogPresentation {
        DialogPresentation(id: id, dismissible: true, view: AnyView(EmptyView()), close: {})
    }

    private func reduce(_ values: [DialogPresentation?]) -> DialogPresentation? {
        var result: DialogPresentation?
        for value in values { DialogPreferenceKey.reduce(value: &result, nextValue: { value }) }
        return result
    }

    @Test func aPresentedDialogIsNeverHiddenByClosedOnes() {
        #expect(reduce([nil, presentation("a"), nil])?.id == "a")
        #expect(reduce([presentation("a"), nil, nil])?.id == "a")
        #expect(reduce([nil, nil, presentation("c")])?.id == "c")
        #expect(reduce([nil, nil, nil]) == nil)
    }

    @Test func theFirstPresentedDialogWins() {
        #expect(reduce([nil, presentation("a"), presentation("b")])?.id == "a")
    }
}
