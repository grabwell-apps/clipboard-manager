import XCTest
@testable import ClipCore

final class M21HousekeepingTests: XCTestCase {
    func testVersionsAndWhatsNew() {
        XCTAssertTrue(Versions.isNewer("0.2.0", than: "0.1.9"))
        XCTAssertTrue(Versions.isNewer("0.10.0", than: "0.9.9"))
        XCTAssertFalse(Versions.isNewer("0.2", than: "0.2.0"))
        XCTAssertFalse(Versions.isNewer("0.1.0", than: "0.2.0"))
        XCTAssertEqual(WhatsNew.toShow(current: "0.2.0", lastSeen: "0.1.0").map(\.version), ["0.2.0"])
        XCTAssertEqual(WhatsNew.toShow(current: "0.2.1", lastSeen: "0.1.0").map(\.version), ["0.2.1", "0.2.0"], "newest first")
        XCTAssertEqual(WhatsNew.toShow(current: "0.2.1", lastSeen: "0.2.0").map(\.version), ["0.2.1"])
        XCTAssertEqual(WhatsNew.toShow(current: "0.2.0", lastSeen: ""), [], "a first run shows nothing")
        XCTAssertEqual(WhatsNew.toShow(current: "0.2.0", lastSeen: "0.2.0"), [])
        XCTAssertEqual(WhatsNew.toShow(current: "0.1.5", lastSeen: "0.1.0"), [], "entries for later versions wait")
    }

    func testUsageStats() {
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func item(_ text: String, daysAgo: Double, app: String?, copies: Int = 1, pasted: Bool = false) -> ClipItem {
            var i = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(text.utf8))], application: app)
            i.firstCopiedAt = now.addingTimeInterval(-daysAgo * 86_400)
            i.numberOfCopies = copies
            if pasted { i.pastedAt = now }
            return i
        }
        let list = [item("a", daysAgo: 0, app: "x", copies: 3, pasted: true), item("b", daysAgo: 0, app: "x"), item("c", daysAgo: 2, app: "y"),
                    item("d", daysAgo: 40, app: nil)]
        let s = UsageStats.compute(list, now: now, dayCount: 14, calendar: cal)
        XCTAssertEqual(s.days.count, 14)
        XCTAssertEqual(s.days.last?.copies, 2, "today")
        XCTAssertEqual(s.days[11].copies, 1, "two days ago")
        XCTAssertEqual(s.days.reduce(0) { $0 + $1.copies }, 3, "older items fall outside the chart")
        XCTAssertEqual(s.items, 4); XCTAssertEqual(s.copies, 6); XCTAssertEqual(s.pasted, 1)
        XCTAssertEqual(s.topApps.map(\.0), ["x", "y"])
        XCTAssertEqual(s.byCategory.first?.1, 4)
    }

    func testSettingsFile() throws {
        var mine = Settings()
        mine.profiles = ["Work"]; mine.welcomeDone = true; mine.lastSeenVersion = "0.2.0"; mine.historyLimit = 123
        var other = Settings()
        other.historyLimit = 999; other.profiles = ["Elsewhere"]; other.welcomeDone = false; other.colorTheme = "ocean"
        let data = SettingsFile.export(other)
        let read = try SettingsFile.read(data, keeping: mine)
        XCTAssertEqual(read.historyLimit, 999); XCTAssertEqual(read.colorTheme, "ocean")
        XCTAssertEqual(read.profiles, ["Work"], "profiles stay with this Mac"); XCTAssertTrue(read.welcomeDone)
        XCTAssertThrowsError(try SettingsFile.read(Data("{\"a\":1}".utf8), keeping: mine))
        let newer = Data("{\"format\":\"grabwell-clipboard-settings\",\"formatVersion\":9,\"settings\":{}}".utf8)
        XCTAssertThrowsError(try SettingsFile.read(newer, keeping: mine)) { XCTAssertEqual($0 as? SettingsFile.Problem, .newerFormat) }
        let reset = SettingsFile.reset(keeping: mine)
        XCTAssertEqual(reset.historyLimit, Settings().historyLimit); XCTAssertEqual(reset.profiles, ["Work"]); XCTAssertEqual(reset.lastSeenVersion, "0.2.0")
    }

    func testAppLocation() {
        let home = "/Users/someone"
        XCTAssertFalse(AppLocation.shouldOffer(bundlePath: "/Applications/Grabwell Clipboard.app", home: home, alreadyOffered: false))
        XCTAssertFalse(AppLocation.shouldOffer(bundlePath: "/Users/someone/Applications/Grabwell Clipboard.app", home: home, alreadyOffered: false))
        XCTAssertTrue(AppLocation.shouldOffer(bundlePath: "/Users/someone/Downloads/Grabwell Clipboard.app", home: home, alreadyOffered: false))
        XCTAssertFalse(AppLocation.shouldOffer(bundlePath: "/Users/someone/Downloads/Grabwell Clipboard.app", home: home, alreadyOffered: true))
        XCTAssertFalse(AppLocation.shouldOffer(bundlePath: "/Users/someone/dev/.build/debug", home: home, alreadyOffered: false), "not an app bundle")
        XCTAssertTrue(AppLocation.mustCopy("/Volumes/Grabwell Clipboard/Grabwell Clipboard.app"))
        XCTAssertTrue(AppLocation.mustCopy("/private/var/folders/x/AppTranslocation/ABC/d/Grabwell Clipboard.app"))
        XCTAssertFalse(AppLocation.mustCopy("/Users/someone/Downloads/Grabwell Clipboard.app"))
        XCTAssertEqual(AppLocation.destination(for: "/Users/someone/Downloads/Grabwell Clipboard.app"), "/Applications/Grabwell Clipboard.app")
    }

    func testTipsRhythm() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(Tips.due(count: 10, shown: 0, firstUse: start, lastTip: nil, now: start.addingTimeInterval(3600)), "not on the first day")
        XCTAssertEqual(Tips.due(count: 10, shown: 0, firstUse: start, lastTip: nil, now: start.addingTimeInterval(86_400)), 0)
        let last = start.addingTimeInterval(86_400)
        XCTAssertNil(Tips.due(count: 10, shown: 1, firstUse: start, lastTip: last, now: last.addingTimeInterval(2 * 86_400)))
        XCTAssertEqual(Tips.due(count: 10, shown: 1, firstUse: start, lastTip: last, now: last.addingTimeInterval(3 * 86_400)), 1)
        XCTAssertNil(Tips.due(count: 10, shown: 10, firstUse: start, lastTip: nil, now: last.addingTimeInterval(30 * 86_400)), "all shown")
        XCTAssertNil(Tips.due(count: 10, shown: 0, firstUse: nil, lastTip: nil, now: last))
    }

    func testSetupCardsAndSecondCopy() {
        let all: Set<SetupCard> = [.examples, .accessibility, .startAtLogin, .permissionLost]
        XCTAssertEqual(SetupCard.visible(all, dismissed: []), [.permissionLost, .accessibility])
        XCTAssertEqual(SetupCard.visible(all, dismissed: ["accessibility", "permissionLost"]), [.permissionLost, .startAtLogin], "a lost permission can't be dismissed")
        XCTAssertEqual(SetupCard.visible([], dismissed: []), [])
        XCTAssertTrue(SingleInstance.shouldStepAside(running: [10, 20], me: 20))
        XCTAssertFalse(SingleInstance.shouldStepAside(running: [20], me: 20))
    }

    func testDiagnosticsLeaveOutPersonalText() {
        var s = Settings()
        s.ignoredPatterns = ["secret-project"]; s.customSearch = "https://intranet.example/q=%s"; s.externalEditor = "/Applications/Secret.app"
        s.archiveFolder = "/Users/someone/private"
        let summary = Dictionary(uniqueKeysWithValues: Diagnostics.settingsSummary(s))
        let joined = summary.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        for leak in ["secret-project", "intranet", "Secret.app", "/Users/someone"] { XCTAssertFalse(joined.contains(leak), leak) }
        XCTAssertEqual(summary["ignoredPatterns"], "1 entries")
        XCTAssertEqual(summary["theme"], "system")
        XCTAssertEqual(summary["paused"], "off")
        var log = DiagnosticsLog()
        let t = Date()
        log.add("detail", at: t)
        XCTAssertTrue(log.events.isEmpty, "details only while recording")
        log.add("error", at: t, always: true)
        log.recordingUntil = t.addingTimeInterval(600)
        log.add("detail", at: t.addingTimeInterval(1))
        log.add("late", at: t.addingTimeInterval(601))
        XCTAssertEqual(log.events.map(\.text), ["error", "detail"])
        for i in 0..<600 { log.add("e\(i)", at: t, always: true) }
        XCTAssertEqual(log.events.count, DiagnosticsLog.maxEvents)
    }

    func testM21SettingsDefaults() {
        let s = Settings.decode(Data("{\"keepHistory\":true}".utf8))
        XCTAssertEqual(s.lastSeenVersion, ""); XCTAssertTrue(s.tipsOn); XCTAssertEqual(s.tipsShown, 0)
        XCTAssertNil(s.lastTipAt); XCTAssertNil(s.firstUseAt); XCTAssertEqual(s.dismissedCards, [])
        XCTAssertFalse(s.moveOffered); XCTAssertFalse(s.accessibilityWasGranted)
    }
}
