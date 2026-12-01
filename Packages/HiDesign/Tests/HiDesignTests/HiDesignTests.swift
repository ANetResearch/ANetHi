import Testing
@testable import HiDesign

@Test func lucideIconsHaveGeometry() {
    #expect(!LucideIcon.mic.subpaths.isEmpty)
    #expect(MorphPlan.make(.mic, .stop).subs.count >= 1)
    #expect(MorphPlan.sample(LucideIcon.check.subpaths[0]).count == MorphPlan.n)
}
