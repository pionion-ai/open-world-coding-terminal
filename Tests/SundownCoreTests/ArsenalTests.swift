import XCTest
@testable import SundownCore

final class ArsenalTests: XCTestCase {
    private let all = Arsenal.weapons(custom: [CustomCommand(name: "deploy", overview: "Ship it", takesWords: true),
                                               CustomCommand(name: "sdd-plan")])
    private func weapon(_ id: String) -> Weapon { all.first { $0.id == id }! }
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Catalogue

    func testCatalogueIdsAreUniqueAndComplete() {
        XCTAssertEqual(Set(Arsenal.catalogue.map(\.id)).count, Arsenal.catalogue.count)
        XCTAssertEqual(Arsenal.catalogue.filter { $0.weaponClass.counts }.count, 44)
        XCTAssertEqual(Arsenal.catalogue.filter(\.hidden).count, 6, "six rare cards start face down")
        for weapon in Arsenal.catalogue {
            XCTAssertFalse(weapon.summary.isEmpty, weapon.id)
            XCTAssertFalse(weapon.useWhen.isEmpty, weapon.id)
            XCTAssertFalse(weapon.keywords.isEmpty, weapon.id)
        }
    }

    func testSafetyCommandsAreNeverHiddenAndRiskyOnesConfirm() {
        for id in ["rewind", "compact", "clear"] { XCTAssertFalse(weapon(id).hidden, id) }
        for id in ["clear", "compact", "background", "batch", "deep-research", "schedule", "autofix-pr"] {
            XCTAssertTrue(weapon(id).confirm, id)
        }
        XCTAssertFalse(weapon("rewind").confirm, "rewind opens its own picker")
        XCTAssertEqual(weapon("schedule").cost, "runs in the cloud")
        XCTAssertEqual(weapon("review").cost, "costs tokens")
    }

    func testEveryWheelCommandIsInTheCatalogue() {
        for name in ["model", "effort", "compact", "clear", "resume", "context"] {
            XCTAssertNotNil(Arsenal.catalogue.first { $0.label == "/" + name }, name)
        }
    }

    func testCommandsThatStartNoTurnAreLocal() {
        for name in ["btw", "recap", "diff", "branch", "fork", "goal", "copy", "plan", "advisor", "rewind"] {
            XCTAssertTrue(SlashCommand.isLocal("/" + name), name)
        }
        XCTAssertFalse(SlashCommand.isLocal("/insights"))
        XCTAssertFalse(SlashCommand.isLocal("/review"))
    }

    func testYoursAndTricks() {
        XCTAssertEqual(all.filter { $0.weaponClass == .yours }.map(\.label), ["/deploy", "/sdd-plan"])
        XCTAssertTrue(weapon("yours:deploy").takesWords)
        XCTAssertEqual(weapon("yours:deploy").summary, "Ship it")
        XCTAssertEqual(all.last?.weaponClass, .tricks)
        XCTAssertEqual(weapon("trick-bang").fire, .note)
    }

    func testResolveTypedLines() {
        XCTAssertEqual(Arsenal.resolve(line: "/rewind", in: all)?.id, "rewind")
        XCTAssertEqual(Arsenal.resolve(line: "  /btw what does this do", in: all)?.id, "btw")
        XCTAssertEqual(Arsenal.resolve(line: "/con", in: all)?.id, "context", "a unique start is enough")
        XCTAssertNil(Arsenal.resolve(line: "/co", in: all), "/co could be context, compact or copy")
        XCTAssertEqual(Arsenal.resolve(line: "/cont", in: all)?.id, "context")
        XCTAssertEqual(Arsenal.resolve(line: "/undo", in: all)?.id, "rewind")
        XCTAssertEqual(Arsenal.resolve(line: "/deploy prod", in: all)?.id, "yours:deploy")
        XCTAssertNil(Arsenal.resolve(line: "/c", in: all), "ambiguous")
        XCTAssertNil(Arsenal.resolve(line: "fix the bug", in: all))
        XCTAssertNil(Arsenal.resolve(line: "/", in: all))
    }

    // MARK: Search

    func testSearchByIntent() {
        XCTAssertEqual(Arsenal.search("undo", in: all).first?.id, "rewind")
        XCTAssertEqual(Arsenal.search("revert", in: all).first?.id, "rewind")
        XCTAssertEqual(Arsenal.search("side question", in: all).first?.id, "btw")
        XCTAssertEqual(Arsenal.search("model", in: all).first?.id, "model")
        XCTAssertTrue(Arsenal.search("cost", in: all).contains { $0.id == "usage" })
        XCTAssertEqual(Arsenal.search("ctrl+b", in: all).first?.id, "key-ctrl-b")
        XCTAssertEqual(Arsenal.search("/rew", in: all).first?.id, "rewind")
        XCTAssertTrue(Arsenal.search("", in: all).isEmpty)
        XCTAssertTrue(Arsenal.search("zzzz", in: all).isEmpty)
    }

    func testSearchFindsHiddenCardsAndRanksByUse() {
        XCTAssertTrue(Arsenal.search("delegate", in: all).contains { $0.id == "subtask" })
        let plain = Arsenal.search("background", in: all).map(\.id)
        XCTAssertTrue(plain.contains("tasks") && plain.contains("key-ctrl-b"))
        let used = Arsenal.search("review", in: all, uses: ["security-review": 9]).map(\.id)
        XCTAssertEqual(used.first, "review", "a name match still beats a much-used weaker match")
        XCTAssertTrue(used.contains("security-review"))
        XCTAssertEqual(Arsenal.search("conversation", in: all).first?.id, "rewind", "ties keep catalogue order")
        XCTAssertEqual(Arsenal.search("conversation", in: all, uses: ["export": 5]).first?.id, "export", "ties go to the one used most")
    }

    func testNearestForNoMatch() {
        XCTAssertEqual(Arsenal.nearest("rewnd", in: all).first?.id, "rewind")
        XCTAssertLessThanOrEqual(Arsenal.nearest("compct", in: all).count, 3)
        XCTAssertTrue(Arsenal.nearest("?", in: all).isEmpty)
    }

    // MARK: Firing

    func testDecideForPlainCommands() {
        let context = weapon("context")
        XCTAssertEqual(Arsenal.decide(context, busy: false, promptEmpty: true, confirmed: false), .fire)
        XCTAssertEqual(Arsenal.decide(context, busy: true, promptEmpty: true, confirmed: false), .queue("when Claude is idle"))
        XCTAssertEqual(Arsenal.decide(context, busy: false, promptEmpty: false, confirmed: false), .queue("waiting for an empty prompt"),
                       "never type into a prompt that has text")
    }

    func testDecideForMidTurnAndAnyTimeWeapons() {
        XCTAssertEqual(Arsenal.decide(weapon("btw"), busy: true, promptEmpty: true, confirmed: false), .fire)
        XCTAssertEqual(Arsenal.decide(weapon("btw"), busy: true, promptEmpty: false, confirmed: false), .queue("waiting for an empty prompt"))
        XCTAssertEqual(Arsenal.decide(weapon("key-ctrl-b"), busy: true, promptEmpty: false, confirmed: false), .fire, "keys bypass the queue")
        XCTAssertEqual(Arsenal.decide(weapon("key-ctrl-b"), busy: false, promptEmpty: true, confirmed: false),
                       .refuse("Works while Claude is running something"))
        XCTAssertEqual(Arsenal.decide(weapon("key-ctrl-t"), busy: true, promptEmpty: false, confirmed: false), .fire)
        XCTAssertEqual(Arsenal.decide(weapon("key-ctrl-s"), busy: false, promptEmpty: false, confirmed: false), .fire)
    }

    func testDecideForConfirmWeapons() {
        let clear = weapon("clear")
        XCTAssertEqual(Arsenal.decide(clear, busy: false, promptEmpty: true, confirmed: false), .confirm)
        XCTAssertEqual(Arsenal.decide(clear, busy: false, promptEmpty: true, confirmed: true), .fire)
        XCTAssertEqual(Arsenal.decide(clear, busy: true, promptEmpty: true, confirmed: true), .refuse("Wait until Claude is idle"),
                       "a lasting-effect command is never queued")
        XCTAssertEqual(Arsenal.decide(clear, busy: false, promptEmpty: false, confirmed: true),
                       .refuse("Your prompt has text: send it or clear it first"))
    }

    func testDecideForNotesAndUnavailable() {
        XCTAssertEqual(Arsenal.decide(weapon("trick-at"), busy: false, promptEmpty: true, confirmed: false),
                       .refuse("A habit, not a command: nothing to fire"))
        var gone = weapon("recap")
        gone.available = false
        XCTAssertEqual(Arsenal.decide(gone, busy: false, promptEmpty: true, confirmed: false), .refuse("Not in your Claude Code version"))
    }

    func testTypedText() {
        XCTAssertEqual(Arsenal.typedText(weapon("context"))?.text, "/context")
        XCTAssertEqual(Arsenal.typedText(weapon("context"))?.pressReturn, true)
        XCTAssertEqual(Arsenal.typedText(weapon("btw"))?.text, "/btw ")
        XCTAssertEqual(Arsenal.typedText(weapon("btw"))?.pressReturn, false, "words-needed weapons are left for the person to finish")
        XCTAssertNil(Arsenal.typedText(weapon("key-ctrl-b")))
    }

    // MARK: Progress

    func testFoundStarsAndFirstUse() {
        var progress = ArsenalProgress()
        XCTAssertFalse(progress.isFound(weapon("rewind")))
        XCTAssertTrue(progress.recordUse("rewind", in: all))
        XCTAssertFalse(progress.recordUse("rewind", in: all))
        XCTAssertTrue(progress.isFound(weapon("rewind")))
        XCTAssertEqual(progress.stars("rewind"), 1)
        for _ in 0..<3 { progress.recordUse("rewind", in: all) }
        XCTAssertEqual(progress.stars("rewind"), 2)
        for _ in 0..<15 { progress.recordUse("rewind", in: all) }
        XCTAssertEqual(progress.stars("rewind"), 3)
        XCTAssertEqual(progress.stars("diff"), 0)
    }

    func testReadingCountsOnlyForRiskyOrCostlyWeapons() {
        var progress = ArsenalProgress()
        progress.markRead("clear", in: all)
        progress.markRead("review", in: all)
        progress.markRead("diff", in: all)
        XCTAssertTrue(progress.isFound(weapon("clear")), "the count must never reward firing /clear")
        XCTAssertTrue(progress.isFound(weapon("review")))
        XCTAssertFalse(progress.isFound(weapon("diff")))
        XCTAssertEqual(progress.stars("clear"), 0, "stars need real uses")
    }

    func testCountLeavesOutYoursTricksAndUnavailable() {
        var progress = ArsenalProgress()
        XCTAssertEqual(progress.count(in: all).total, 44)
        progress.recordUse("yours:deploy", in: all)
        progress.recordUse("diff", in: all)
        progress.toggleMarked("model", in: all)
        XCTAssertEqual(progress.count(in: all).found, 2)
        var fewer = all
        fewer[fewer.firstIndex { $0.id == "diff" }!].available = false
        XCTAssertEqual(progress.count(in: fewer).total, 43)
        XCTAssertEqual(progress.count(in: fewer).found, 1)
        XCTAssertEqual(progress.count(in: all, of: .recon).found, 1)
        XCTAssertEqual(progress.count(in: all, of: .recon).total, 8)
    }

    func testRankThresholdsAndRankIsKept() {
        var progress = ArsenalProgress()
        XCTAssertEqual(progress.rank(in: all), 0)
        let counted = all.filter { $0.weaponClass.counts }
        for weapon in counted.prefix(9) { progress.recordUse(weapon.id, in: all) }      // 9/44 = 20.5%
        XCTAssertEqual(Arsenal.ranks[progress.rank(in: all)], "RUNNER")
        for weapon in counted.prefix(27) { progress.recordUse(weapon.id, in: all) }     // 27/44 = 61%
        XCTAssertEqual(Arsenal.ranks[progress.rank(in: all)], "KINGPIN OF THE TAYELET", "top rank at 60%, not 100%")
        let bigger = all + (0..<60).map { n in
            Weapon(id: "new\(n)", name: "N", label: "/n\(n)", key: nil, weaponClass: .recon, summary: "s", useWhen: "u", keywords: [],
                   when: .idle, takesWords: false, confirm: false, cost: nil, hidden: false, symbol: "bolt", fire: .type("/n\(n)"))
        }
        XCTAssertEqual(progress.rank(in: bigger), 4, "a rank once reached survives a bigger catalogue")
    }

    func testPins() {
        var progress = ArsenalProgress()
        for n in 0..<8 { XCTAssertEqual(progress.togglePin("w\(n)"), .pinned) }
        XCTAssertEqual(progress.togglePin("ninth"), .full)
        XCTAssertEqual(progress.pins.count, 8)
        XCTAssertEqual(progress.togglePin("w3"), .unpinned)
        XCTAssertEqual(progress.togglePin("ninth"), .pinned)
        XCTAssertEqual(progress.pins.last, "ninth")
    }

    func testInsightsNudgeTiming() {
        var progress = ArsenalProgress()
        for _ in 0..<10 { progress.sessionStarted(at: t0) }
        XCTAssertFalse(progress.insightsDue(now: t0.addingTimeInterval(2 * 86400)), "ten sessions in two days is too soon")
        XCTAssertTrue(progress.insightsDue(now: t0.addingTimeInterval(15 * 86400)))
        progress.lastInsights = t0.addingTimeInterval(15 * 86400)
        XCTAssertFalse(progress.insightsDue(now: t0.addingTimeInterval(30 * 86400)))
        XCTAssertTrue(progress.insightsDue(now: t0.addingTimeInterval(46 * 86400)))
        var few = ArsenalProgress()
        for _ in 0..<9 { few.sessionStarted(at: t0) }
        XCTAssertFalse(few.insightsDue(now: t0.addingTimeInterval(60 * 86400)))
    }

    func testProgressSurvivesOlderFilesAndRoundTrips() throws {
        let old = try JSONDecoder().decode(ArsenalProgress.self, from: Data(#"{"uses":{"diff":2}}"#.utf8))
        XCTAssertEqual(old.useCount("diff"), 2)
        XCTAssertTrue(old.pins.isEmpty)
        var progress = ArsenalProgress()
        progress.recordUse("diff", in: all)
        _ = progress.togglePin("diff")
        progress.remember(tip: "compact", text: "x", at: t0)
        let copy = try JSONDecoder().decode(ArsenalProgress.self, from: JSONEncoder().encode(progress))
        XCTAssertEqual(copy, progress)
        for n in 0..<14 { progress.remember(tip: "w", text: "\(n)", at: t0) }
        XCTAssertEqual(progress.recentTips.count, 10)
        XCTAssertEqual(progress.recentTips.first?.text, "13")
    }

    func testWeaponOfTheDay() {
        var progress = ArsenalProgress()
        let first = Arsenal.weaponOfTheDay(in: all, progress: progress, day: 100)
        XCTAssertEqual(first, Arsenal.weaponOfTheDay(in: all, progress: progress, day: 100), "the same all day")
        XCTAssertNotEqual(first, Arsenal.weaponOfTheDay(in: all, progress: progress, day: 101))
        XCTAssertEqual(first?.confirm, false)
        for weapon in all { progress.recordUse(weapon.id, in: all); progress.markRead(weapon.id, in: all) }
        XCTAssertNil(Arsenal.weaponOfTheDay(in: all, progress: progress, day: 100))
    }

    // MARK: Levels and achievements

    func testLevels() {
        XCTAssertEqual(Arsenal.level(xp: 0), LevelInfo(level: 1, into: 0, needed: 100))
        XCTAssertEqual(Arsenal.level(xp: 99).level, 1)
        XCTAssertEqual(Arsenal.level(xp: 100), LevelInfo(level: 2, into: 0, needed: 150))
        XCTAssertEqual(Arsenal.level(xp: 250).level, 3)
        XCTAssertEqual(Arsenal.level(xp: 300), LevelInfo(level: 3, into: 50, needed: 200))
        XCTAssertEqual(Arsenal.level(xp: 300).fraction, 0.25)
    }

    func testXPComesFromFindsUsesStarsAndTips() {
        var progress = ArsenalProgress()
        XCTAssertEqual(progress.xp(in: all), 0)
        progress.recordUse("diff", in: all)
        XCTAssertEqual(progress.xp(in: all), 40 + 5 + 30, "found, one use, first star")
        for _ in 0..<40 { progress.recordUse("diff", in: all) }
        XCTAssertEqual(progress.xp(in: all), 40 + 100 + 90, "uses stop paying after twenty")
        progress.tipsAccepted = 2
        XCTAssertEqual(progress.xp(in: all), 230 + 30)
        progress.markRead("clear", in: all)
        XCTAssertEqual(progress.xp(in: all), 260 + 40, "reading a risky card pays as a find, with no need to fire it")
    }

    func testAchievements() {
        var progress = ArsenalProgress()
        XCTAssertTrue(Achievement.pending(progress, in: all).isEmpty)
        progress.recordUse("diff", in: all)
        XCTAssertEqual(Achievement.pending(progress, in: all), [.firstShot])
        progress.celebrated.insert("firstShot")
        XCTAssertTrue(Achievement.pending(progress, in: all).isEmpty, "each is celebrated once")
        for weapon in all where weapon.weaponClass == .keys { progress.recordUse(weapon.id, in: all) }
        XCTAssertEqual(Achievement.pending(progress, in: all), [.keys])
        for _ in 0..<20 { progress.recordUse("diff", in: all) }
        XCTAssertTrue(Achievement.pending(progress, in: all).contains(.sharpshooter))
        for weapon in all.filter({ $0.weaponClass.counts }).prefix(22) { progress.recordUse(weapon.id, in: all) }
        let pending = Achievement.pending(progress, in: all)
        XCTAssertTrue(pending.contains(.collector) && pending.contains(.halfway))
        progress.tipsAccepted = 3
        XCTAssertTrue(Achievement.pending(progress, in: all).contains(.tipTaker))
        XCTAssertEqual(Achievement.getaway.detail, "Found every Getaway weapon")
    }

    // MARK: Tips

    private func signals(_ change: (inout TipSignals) -> Void) -> TipSignals {
        var s = TipSignals()
        change(&s)
        return s
    }

    func testEachRuleMatchesItsSignal() {
        XCTAssertTrue(TipRule.compact.matches(signals { $0.heat = 4 }))
        XCTAssertFalse(TipRule.compact.matches(signals { $0.heat = 3 }))
        XCTAssertTrue(TipRule.context.matches(signals { $0.heat = 3 }))
        XCTAssertFalse(TipRule.context.matches(signals { $0.heat = 4 }))
        XCTAssertTrue(TipRule.recap.matches(signals { $0.returnedFromAway = true; $0.midConversation = true }))
        XCTAssertFalse(TipRule.recap.matches(signals { $0.returnedFromAway = true }), "nothing to recap before the first turn")
        XCTAssertTrue(TipRule.background.matches(signals { $0.shellSeconds = 31 }))
        XCTAssertFalse(TipRule.background.matches(signals { $0.shellSeconds = 12 }))
        XCTAssertTrue(TipRule.rewind.matches(signals { $0.promptUndo = true }))
        XCTAssertTrue(TipRule.diff.matches(signals { $0.editedThisTurn = 5 }))
        XCTAssertFalse(TipRule.diff.matches(signals { $0.editedThisTurn = 4 }))
        XCTAssertTrue(TipRule.tasks.matches(signals { $0.helpersOut = 3 }))
        XCTAssertTrue(TipRule.btw.matches(signals { $0.promptAside = true }))
        XCTAssertTrue(TipRule.loop.matches(signals { $0.samePromptRun = 3 }))
        XCTAssertFalse(TipRule.loop.matches(signals { $0.samePromptRun = 2 }))
        XCTAssertFalse(TipRule.allCases.contains { $0.matches(TipSignals()) }, "a quiet session gets no tips")
    }

    func testTipActions() {
        XCTAssertEqual(TipRule.compact.action, .review, "a tip never fires a lasting-effect command in one key")
        XCTAssertEqual(TipRule.btw.action, .none, "teaching only")
        XCTAssertEqual(TipRule.background.action, .fire)
        for rule in TipRule.allCases { XCTAssertNotNil(Arsenal.catalogue.first { $0.id == rule.weaponID }, rule.rawValue) }
    }

    func testPromptWording() {
        XCTAssertTrue(TipSignals.isUndo("Undo that last change"))
        XCTAssertTrue(TipSignals.isUndo("  revert it"))
        XCTAssertFalse(TipSignals.isUndo("add an undo button"))
        XCTAssertTrue(TipSignals.isAside("Quick question: what is a mutex?"))
        XCTAssertFalse(TipSignals.isAside("answer the question"))
    }

    func testPromptRunIgnoresShortRepeats() {
        var run = PromptRun()
        for _ in 0..<5 { run.add("continue") }
        XCTAssertEqual(run.count, 0, "continue, yes, go on are ordinary")
        for _ in 0..<3 { run.add("check whether the deploy has finished yet") }
        XCTAssertEqual(run.count, 3)
        run.add("check whether the build has finished yet!")
        XCTAssertEqual(run.count, 1)
    }

    func testStateTipsOutrankTeachingAndIgnoreTheGap() {
        let engine = TipEngine()
        var progress = ArsenalProgress()
        progress.lastTeachingTip = t0
        let both = signals { $0.heat = 4; $0.editedThisTurn = 9 }
        XCTAssertEqual(engine.next(both, progress: progress, now: t0.addingTimeInterval(30)), .compact)
        let teaching = signals { $0.editedThisTurn = 9 }
        XCTAssertNil(engine.next(teaching, progress: progress, now: t0.addingTimeInterval(30)), "one teaching tip per ten minutes")
        XCTAssertEqual(engine.next(teaching, progress: progress, now: t0.addingTimeInterval(601)), .diff)
    }

    func testStateTipShowsOncePerSessionButEverySession() {
        var engine = TipEngine()
        var progress = ArsenalProgress()
        for _ in 0..<9 { progress.recordUse("compact", in: all) }
        let hot = signals { $0.heat = 5 }
        XCTAssertEqual(engine.next(hot, progress: progress, now: t0), .compact, "still warned after using /compact many times")
        engine.left(.compact, dismissed: false, progress: &progress, now: t0)
        XCTAssertNil(engine.next(hot, progress: progress, now: t0.addingTimeInterval(900)))
        XCTAssertEqual(TipEngine().next(hot, progress: progress, now: t0.addingTimeInterval(900)), .compact, "a new session warns again")
        XCTAssertNil(progress.tipShown["compact"], "state tips have no lifetime count")
    }

    func testTeachingTipLimits() {
        var progress = ArsenalProgress()
        let edited = signals { $0.editedThisTurn = 6 }
        for showing in 0..<3 {
            var engine = TipEngine()
            let now = t0.addingTimeInterval(Double(showing) * 1000)
            XCTAssertEqual(engine.next(edited, progress: progress, now: now), .diff)
            engine.left(.diff, dismissed: false, progress: &progress, now: now)
        }
        XCTAssertNil(TipEngine().next(edited, progress: progress, now: t0.addingTimeInterval(9000)), "three showings, ever")

        var learner = ArsenalProgress()
        learner.recordUse("diff", in: all)
        XCTAssertEqual(TipEngine().next(edited, progress: learner, now: t0), .diff)
        learner.recordUse("diff", in: all)
        XCTAssertNil(TipEngine().next(edited, progress: learner, now: t0), "stops once the weapon has been used twice")

        var marked = ArsenalProgress()
        marked.toggleMarked("diff", in: all)
        XCTAssertNil(TipEngine().next(edited, progress: marked, now: t0))
    }

    func testDismissedTipIsNotCountedAndMutedTipNeverShows() {
        var engine = TipEngine()
        var progress = ArsenalProgress()
        let edited = signals { $0.editedThisTurn = 6 }
        engine.left(.diff, dismissed: true, progress: &progress, now: t0)
        XCTAssertNil(progress.tipShown["diff"])
        XCTAssertNil(progress.lastTeachingTip, "a dismissed tip does not use up the ten-minute slot")
        XCTAssertNil(engine.next(edited, progress: progress, now: t0), "but it does not pop straight back")
        progress.muted.insert("compact")
        XCTAssertNil(TipEngine().next(signals { $0.heat = 5 }, progress: progress, now: t0))
    }

    // MARK: Input line

    private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

    func testTypingAndSubmitting() {
        var line = InputLine()
        XCTAssertTrue(line.isEmpty)
        XCTAssertEqual(line.feed(bytes("/rewi")), [])
        XCTAssertFalse(line.isEmpty)
        XCTAssertEqual(line.feed(bytes("x\u{7F}nd\r")), [.submitted("/rewind")])
        XCTAssertTrue(line.isEmpty)
        XCTAssertEqual(line.feed(bytes("\r")), [], "Return on an empty line submits nothing")
    }

    func testClearingKeys() {
        var line = InputLine()
        _ = line.feed(bytes("some words here"))
        _ = line.feed([0x17])
        XCTAssertEqual(line.text, "some words ")
        _ = line.feed([0x15])
        XCTAssertTrue(line.isEmpty)
        _ = line.feed(bytes("abc"))
        _ = line.feed([0x03])
        XCTAssertTrue(line.isEmpty)
    }

    func testShortcutKeys() {
        var line = InputLine()
        XCTAssertEqual(line.feed([0x02]), [.key("key-ctrl-b")])
        XCTAssertEqual(line.feed([0x14]), [.key("key-ctrl-t")])
        XCTAssertEqual(line.feed(bytes("\u{1B}[Z")), [.key("key-shift-tab")])
        XCTAssertEqual(line.feed(bytes("\u{1B}p")), [.key("key-opt-p")])
        _ = line.feed(bytes("half a thought"))
        XCTAssertEqual(line.feed([0x13]), [.key("key-ctrl-s")])
        XCTAssertTrue(line.isEmpty, "Ctrl+S parks the prompt")
    }

    func testEscapeTwiceOnAnEmptyLineIsRewind() {
        var line = InputLine()
        XCTAssertEqual(line.feed([0x1B]), [])
        XCTAssertEqual(line.feed([0x1B]), [.key("rewind")])
        _ = line.feed(bytes("draft"))
        XCTAssertEqual(line.feed([0x1B]), [])
        XCTAssertEqual(line.feed([0x1B]), [], "with text, Esc Esc clears the draft instead")
        XCTAssertTrue(line.isEmpty)
        XCTAssertEqual(line.feed([0x1B]), [])
        _ = line.feed(bytes("a"))
        XCTAssertEqual(line.feed([0x1B]), [], "a key in between breaks the pair")
    }

    func testTerminalRepliesAndArrowsAreNotText() {
        var line = InputLine()
        XCTAssertEqual(line.feed(bytes("\u{1B}[12;40R\u{1B}[I\u{1B}[<0;10;5M\u{1B}[C\u{1B}[D")), [])
        XCTAssertTrue(line.isEmpty)
        _ = line.feed(bytes("\u{1B}[A"))
        XCTAssertFalse(line.isEmpty, "an up arrow may have recalled an earlier prompt")
        XCTAssertEqual(line.feed(bytes("\r")), [], "we cannot see recalled text, so nothing is reported")
        XCTAssertTrue(line.isEmpty)
    }

    func testTerminalStringRepliesAreNotText() {
        var line = InputLine()
        // Colour answers (ended by ST or BEL), a version answer and a device-attributes answer.
        XCTAssertEqual(line.feed(bytes("\u{1B}]11;rgb:1414/0b0b/2e2e\u{1B}\\")), [])
        XCTAssertEqual(line.feed(bytes("\u{1B}]10;rgb:ffff/f1f1/e0e0\u{07}")), [])
        XCTAssertEqual(line.feed(bytes("\u{1B}P>|SwiftTerm 1.0\u{1B}\\\u{1B}[?65;4;1c")), [])
        XCTAssertEqual(line.feed(bytes("\u{1B}[M !!")), [], "an old-style mouse report carries three raw bytes")
        XCTAssertTrue(line.isEmpty, "none of that was typed")
        XCTAssertEqual(line.feed(bytes("/usage\r")), [.submitted("/usage")])
    }

    func testPasteIsTextNotKeys() {
        var line = InputLine()
        XCTAssertEqual(line.feed(bytes("\u{1B}[200~/diff\u{02} now\u{1B}[201~")), [])
        XCTAssertEqual(line.text, "/diff\u{02} now")
        XCTAssertEqual(line.feed(bytes("\r")), [.submitted("/diff\u{02} now")])
    }

    func testMultiLinePrompt() {
        var line = InputLine()
        _ = line.feed(bytes("first\u{1B}\rsecond"))
        XCTAssertEqual(line.feed(bytes("\r")), [.submitted("first\nsecond")])
    }
}
