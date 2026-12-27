import XCTest
@testable import Katecheo

final class KCScrollChromeTests: XCTestCase {
    func testTabBarClearance_whenFloatingBarTallerThanSafeArea() {
        // Liquid Glass floating tab ~83pt over home-indicator safe area ~34pt.
        let clearance = KCScrollChrome.tabBarClearance(
            tabBarHeight: 83,
            safeAreaBottom: 34,
            tabBarMinYInView: 800,
            viewHeight: 844
        )
        // height-safeArea = 49; overlap = 844-800-34 = 10 → max is 49 + md.
        XCTAssertEqual(clearance, 49 + KCDesign.Space.md, accuracy: 0.5)
    }

    func testTabBarClearance_usesOverlapWhenLarger() {
        let clearance = KCScrollChrome.tabBarClearance(
            tabBarHeight: 49,
            safeAreaBottom: 34,
            tabBarMinYInView: 700,
            viewHeight: 844
        )
        // overlap = 844 - 700 - 34 = 110
        XCTAssertEqual(clearance, 110 + KCDesign.Space.md, accuracy: 0.5)
    }

    @MainActor
    func testRefreshControl_defersEndUntilMinimumDuration() {
        // UIRefreshControl only tracks refreshing state once attached to a
        // scroll view in a window, so host it like the real screens do.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let scroll = UIScrollView(frame: window.bounds)
        scroll.contentSize = CGSize(width: 390, height: 2000)
        let control = KCRefreshControl()
        scroll.refreshControl = control
        window.addSubview(scroll)
        window.makeKeyAndVisible()
        control.beginRefreshing()
        XCTAssertTrue(control.isRefreshing)
        control.endRefreshing()
        XCTAssertTrue(control.testing_isEndDeferred,
                      "an instantly-resolved refresh must not collapse the inset mid-pull")
        XCTAssertTrue(control.isRefreshing)
        let done = expectation(description: "deferred end fires")
        DispatchQueue.main.asyncAfter(deadline: .now() + KCRefreshControl.minimumVisibleDuration + 0.4) {
            XCTAssertFalse(control.isRefreshing)
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
        window.isHidden = true
    }

    func testTabBarClearance_zeroWhenNoTabBar() {
        let clearance = KCScrollChrome.tabBarClearance(
            tabBarHeight: 0,
            safeAreaBottom: 34,
            tabBarMinYInView: nil,
            viewHeight: 844
        )
        XCTAssertEqual(clearance, 0, accuracy: 0.1)
    }
}
