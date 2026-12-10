import CoreGraphics
import Testing
@testable import IslandCore

/// Frames recorded on a 14" MacBook (primary, 1512 pt) with a 1920 pt external display to its right.
private let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let external = CGRect(x: 1512, y: 417, width: 1920, height: 1080)
private func item(_ minX: CGFloat, _ maxX: CGFloat, y: CGFloat = 949, _ n: Int) -> MenuBarItemFrame {
    MenuBarItemFrame(id: "i\(n)", owner: "o", frame: CGRect(x: minX, y: y, width: maxX - minX, height: 24), isOverflowButton: false)
}
private let crowded: [MenuBarItemFrame] = {
    let ranges: [(CGFloat, CGFloat)] = [(1019, 1041), (1048, 1094), (1101, 1123), (1139, 1161), (1177, 1203), (1218, 1252),
        (1258, 1298), (1305, 1331), (1346, 1363), (1375, 1489), (858, 900), (860, 900), (862, 900), (866, 892), (866, 892),
        (866, 900), (866, 900), (868, 892), (868, 892), (868, 892), (868, 892), (868, 892), (876, 892), (882, 899),
        (940, 974), (972, 1012)]
    return ranges.enumerated().map { item($1.0, $1.1, $0) }
}()

@Test func iconsSqueezedBesideTheNotchSpreadPastTheMiddleOfAWideDisplay() {
    let minX = ExternalMenuBar.statusItemsMinX(crowded, target: external, screens: [builtIn, external])!
    #expect(minX < external.midX)   // the reported problem: icons under the pill
    #expect(!ExternalMenuBar.fitsInBar(statusMinX: minX, menusMaxX: nil, screen: external))
}

@Test func aFewIconsLeaveTheMiddleFree() {
    let few = Array(crowded.prefix(10))   // only the ones the MacBook shows
    let minX = ExternalMenuBar.statusItemsMinX(few, target: external, screens: [builtIn, external])!
    #expect(abs(minX - (external.maxX - 23 - 470)) < 1)   // the same span from the right edge
    #expect(ExternalMenuBar.fitsInBar(statusMinX: minX, menusMaxX: 1512 + 420, screen: external))
}

@Test func framesAlreadyOnTheExternalBarAreUsedAsTheyAre() {
    let onExternal = [item(2900, 2930, y: 1470, 1), item(3000, 3020, y: 1470, 2)]
    #expect(ExternalMenuBar.statusItemsMinX(onExternal + crowded, target: external, screens: [builtIn, external]) == 2900)
}

@Test func longAppMenusAlsoMoveThePillDown() {
    let menus = ExternalMenuBar.menusMaxX(900, target: external, screens: [builtIn, external])!
    #expect(menus == CGFloat(2412))
    #expect(!ExternalMenuBar.fitsInBar(statusMinX: nil, menusMaxX: menus, screen: external))
    #expect(ExternalMenuBar.fitsInBar(statusMinX: nil, menusMaxX: nil, screen: external))   // no Accessibility: stays in the bar
}

@Test func pillBelowTheBarIsTheOldPlaceAndStaysCentred() {
    let inBar = NotchGeometry(floatingOn: external, menuBarInset: 30)
    let below = NotchGeometry(floatingOn: external, menuBarInset: 30, inMenuBar: false)
    #expect(inBar.notchRect == CGRect(x: external.midX - 48, y: external.maxY - 29, width: 96, height: 28))
    #expect(below.notchRect == CGRect(x: external.midX - 48, y: external.maxY - 30 - 6 - 28, width: 96, height: 28))
    #expect(inBar != below)   // a change rebuilds the island
    for g in [inBar, below] {
        let compact = IslandLayout.spec(for: .compact, geometry: g, compactStyle: .wings(leading: 50, trailing: 50))
        #expect(compact.frame.midX == external.midX)   // symmetric about the display's centre
        #expect(compact.frame.width == 2 * ExternalMenuBar.compactHalfWidth)
    }
}
