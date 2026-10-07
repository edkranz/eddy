import Foundation
import Testing
@testable import Eddy

/// Battery: the sounds' audio session is released when idle, and never touched when nothing played.
@MainActor
struct SoundEffectsTests {
    @Test func nothingPlayedNothingReleased() {
        var released = 0
        let sounds = SoundEffects(defaults: makeDefaults(), releaseSession: { released += 1 })
        sounds.releaseIfIdle()
        #expect(sounds.holdsSession == false)
        #expect(released == 0)
    }

    @Test func soundsTurnedOffNeverTakeTheSession() {
        var released = 0
        let defaults = makeDefaults()
        let sounds = SoundEffects(defaults: defaults, releaseSession: { released += 1 })
        sounds.isEnabled = false
        sounds.play(.setLogged)
        #expect(sounds.holdsSession == false)
        sounds.releaseIfIdle()
        #expect(released == 0)
    }

    /// A missing file plays nothing and so takes no session.
    @Test func aMissingSoundTakesNoSession() {
        var released = 0
        let sounds = SoundEffects(defaults: makeDefaults(), bundle: Bundle(for: BundleToken.self),
                                  releaseSession: { released += 1 })
        sounds.play(.restDone)
        #expect(sounds.holdsSession == false)
        sounds.releaseIfIdle()
        #expect(released == 0)
    }
}

private final class BundleToken {}
