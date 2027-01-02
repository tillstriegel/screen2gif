import AppKit
import Foundation
import Testing
@testable import Studio

struct OnboardingTests {
    @Test @MainActor func welcomeOnlyForFreshUnconfiguredLaunch() {
        #expect(RecordingOnboarding.shouldWelcome(seen: false, allowed: false, hasProjects: false, openingFiles: false))
        #expect(!RecordingOnboarding.shouldWelcome(seen: true, allowed: false, hasProjects: false, openingFiles: false))
        #expect(!RecordingOnboarding.shouldWelcome(seen: false, allowed: true, hasProjects: false, openingFiles: false))
        #expect(!RecordingOnboarding.shouldWelcome(seen: false, allowed: false, hasProjects: true, openingFiles: false))
        #expect(!RecordingOnboarding.shouldWelcome(seen: false, allowed: false, hasProjects: false, openingFiles: true))
    }

    @Test @MainActor func permissionStatusFollowsOperatingSystemNotTutorialState() {
        var allowed = false
        let onboarding = RecordingOnboarding(checkAccess: { allowed })
        onboarding.advance()
        #expect(onboarding.step == .permission)
        #expect(!onboarding.allowed)
        allowed = true
        onboarding.refresh()
        #expect(onboarding.allowed)
        allowed = false
        onboarding.refresh()
        #expect(!onboarding.allowed)
        let guide = ScreenGuideState()
        guide.dropped()
        #expect(guide.phase == .dropped)
        guide.didCheck(allowed: false)
        #expect(guide.phase == .dropped)
        guide.didCheck(allowed: true)
        #expect(guide.phase == .ready)
        guide.didCheck(allowed: false)
        #expect(guide.phase == .drag)
    }

    @Test @MainActor func dragWritesActualAppFileURL() throws {
        let url = URL(fileURLWithPath: "/Applications/screen2gif.app", isDirectory: true)
        let view = ApplicationDragView(application: url, icon: NSImage(size: NSSize(width: 48, height: 48)))
        let item = view.dragItem(at: NSPoint(x: 20, y: 30))
        let writer = try #require(item.item as? NSURL)
        #expect(writer == url as NSURL)
        #expect(writer.isFileURL)
    }

    @Test func placementRemainsWithinDisplay() throws {
        let screen = CGRect(x: -1600, y: 100, width: 1600, height: 900)
        let settings = CGRect(x: -1200, y: 220, width: 800, height: 620)
        let placement = try #require(ScreenGuidePlacement.beside(settings, in: screen))
        #expect(screen.contains(placement.frame))
        #expect(!placement.frame.intersects(settings))
        #expect(ScreenGuidePlacement.beside(settings, in: CGRect(x: 0, y: 0, width: 80, height: 80)) == nil)
    }
}
