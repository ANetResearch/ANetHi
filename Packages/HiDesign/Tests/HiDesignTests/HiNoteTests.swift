import Testing
@testable import HiDesign

// MARK: - HiHoldToConfirm（§5.15 / WP1 验收 3）：松手 <0.6s 取消、满 0.6s 触发一次

@Test func holdReleasedEarlyCancels() {
    var m = HiHoldModel(duration: HiNote.hold)
    m.begin(at: 10)
    #expect(m.tick(at: 10.2) == false)
    #expect(m.release(at: 10.59) == false)       // 0.59s < 0.6s：取消
    #expect(m.isHolding == false)
    #expect(m.fired == false)
}

@Test func holdFiresExactlyOnceWhileHeld() {
    var m = HiHoldModel(duration: HiNote.hold)
    m.begin(at: 5)
    #expect(m.tick(at: 5.3) == false)
    #expect(m.tick(at: 5.6) == true)             // 满 0.6s：触发
    #expect(m.tick(at: 5.7) == false)            // 不重复
    #expect(m.release(at: 6.5) == false)         // 松手不补发
}

@Test func holdReleaseAfterFullDurationFiresOnceIfTickMissed() {
    var m = HiHoldModel(duration: HiNote.hold)
    m.begin(at: 0)
    #expect(m.release(at: 0.61) == true)         // 没有 tick 到，松手时补发
    m.begin(at: 1)                               // 新一轮可再触发
    #expect(m.release(at: 1.1) == false)
}

@Test func holdProgressIsClamped() {
    var m = HiHoldModel(duration: 0.6)
    #expect(m.progress(at: 0) == 0)              // 未开始
    m.begin(at: 2)
    #expect(abs(m.progress(at: 2.3) - 0.5) < 1e-9)
    #expect(m.progress(at: 9) == 1)
    #expect(m.progress(at: 1) == 0)
}

@Test func holdDefaultDurationIsSpec() {
    #expect(HiNote.hold == 0.6)
    #expect(HiHoldModel().duration == 0.6)
}

// MARK: - 令牌 / 图标

@Test func noteGeometryMatchesSpec() {
    #expect(HiNote.contentX == 60)
    #expect(HiNote.gutter == 16)
    #expect(HiNote.rail == 44)
    #expect(HiNote.ruleX == 54)
    #expect(HiNote.railTrailingX < HiNote.ruleX)
    #expect(HiNote.undoSeconds == 5)
}

@Test func noteIconsExist() {
    let icons: [LucideIcon] = [.penLine, .audioLines, .stop, .arrowUp, .arrowDown, .scan, .monitorPlay, .clipboard, .camera,
                               .share2, .bot, .shieldCheck, .lock, .circleDashed, .loader, .circleHelp, .check, .x, .search,
                               .ellipsis, .pin, .chevronDown, .play, .link, .image, .mic, .smile, .arrowUpRight]
    for i in icons { #expect(!i.subpaths.isEmpty, "\(i.name)") }
}

// MARK: - 章

@Test func onlyWaitingIsInverted() {
    #expect(HiStampKind.waiting.inverted)
    #expect(!HiStampKind.saved.inverted)
    #expect(!HiStampKind.done.inverted)
}

// MARK: - 计时格式

@Test func clockFormat() {
    #expect(HiTimeFormat.clock(47) == "00:47")
    #expect(HiTimeFormat.clock(3723) == "1:02:03")
}
