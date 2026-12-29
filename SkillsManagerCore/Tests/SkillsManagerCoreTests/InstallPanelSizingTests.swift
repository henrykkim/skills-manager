import CoreGraphics
import Testing
@testable import SkillsManagerCore

@Suite struct InstallPanelSizingTests {
    private typealias Sizing = InstallPanelSizing

    @Test func roomIsMeasuredFromTheToolbarToTheScreenBottom() {
        #expect(Sizing.maximumHeight(toolbarBottom: 500, screenBottom: 76) == 400)
    }

    @Test func aWindowAtTheVeryBottomStillGetsAUsablePanel() {
        #expect(Sizing.maximumHeight(toolbarBottom: 120, screenBottom: 76) == Sizing.minimumPanelHeight)
    }

    @Test func theListKeepsItsFullHeightWhenThereIsRoom() {
        #expect(Sizing.listLimit(limit: 220, listHeight: 220, contentHeight: 400, room: 700) == 220)
    }

    @Test func theListShrinksByExactlyTheOverflowThenSettles() {
        let first = Sizing.listLimit(limit: 220, listHeight: 220, contentHeight: 400, room: 350)
        #expect(first == 170)
        // Redrawn at 170, the content is 350 tall and nothing more changes.
        #expect(Sizing.listLimit(limit: first, listHeight: 170, contentHeight: 350, room: 350) == 170)
    }

    @Test func aListShorterThanItsLimitShrinksFromItsRealHeight() {
        #expect(Sizing.listLimit(limit: 220, listHeight: 150, contentHeight: 330, room: 300) == 120)
    }

    @Test func theListGrowsBackWhenRoomReturns() {
        #expect(Sizing.listLimit(limit: 170, listHeight: 170, contentHeight: 350, room: 380) == 200)
        #expect(Sizing.listLimit(limit: 170, listHeight: 170, contentHeight: 350, room: 900) == 220)
    }

    @Test func theListNeverDisappears() {
        #expect(Sizing.listLimit(limit: 220, listHeight: 220, contentHeight: 600, room: 200) == Sizing.minimumListHeight)
    }

    @Test func aResizeStartsAndEndsExactlyAndNeverOvershoots() {
        #expect(Sizing.height(from: 215, to: 475.5, progress: 0) == 215)
        #expect(Sizing.height(from: 215, to: 475.5, progress: 1) == 475.5)
        #expect(Sizing.height(from: 215, to: 475.5, progress: 3) == 475.5)
        let steps = stride(from: 0.0, through: 1, by: 0.05).map { Sizing.height(from: 215, to: 475.5, progress: $0) }
        #expect(steps == steps.sorted())
    }
}
