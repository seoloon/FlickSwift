import Testing
@testable import FlickUI

/// When a `SelectRow` opens a list on tvOS (`OptionList`), and the symbols of the sections column.
struct OptionListTests {
    @Test func threeOptionsCycleInPlace() {
        #expect(!OptionList.opensList(optionCount: 3))
    }

    @Test func fourOptionsOpenAList() {
        #expect(OptionList.opensList(optionCount: 4))
    }

    @Test func everySectionHasASymbol() {
        #expect(SettingsSection.allCases.allSatisfy { !$0.symbol.isEmpty })
    }
}
