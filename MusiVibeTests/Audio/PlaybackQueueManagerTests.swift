import Foundation
import Testing
@testable import MusiVibe

@Suite("PlaybackQueueManagerTests")
struct PlaybackQueueManagerTests {
    private func makeTrack(_ index: Int) -> Track {
        Track(
            id: "track-\(index)",
            title: "Track \(index)",
            artistName: "Artist \(index)",
            durationSeconds: 180,
            source: .youTube(videoID: "vid\(index)")
        )
    }

    // MARK: - PlaybackModels

    @Test func playbackErrorMessageKeysAndRepeatModeCycling() {
        #expect(PlaybackError.notEmbeddable(videoID: "abc").messageKey == "player.error.not_embeddable")
        #expect(PlaybackError.mediaUnavailable.messageKey == "player.error.media_unavailable")
        #expect(PlaybackError.invalidSource.messageKey == "player.error.invalid_source")
        #expect(PlaybackError.networkUnavailable.messageKey == "player.error.network_unavailable")
        #expect(PlaybackError.playbackFailed("boom").messageKey == "player.error.playback_failed")

        #expect(RepeatMode.allCases == [.off, .all, .one])
        #expect(RepeatMode.off.next() == .all)
        #expect(RepeatMode.all.next() == .one)
        #expect(RepeatMode.one.next() == .off)
    }

    // MARK: - Empty Queue & Play Initialization

    @Test func emptyQueueStateAndSafeNoOpOperations() {
        var queue = PlaybackQueueManager()

        #expect(queue.originalTracks.isEmpty)
        #expect(queue.activeTracks.isEmpty)
        #expect(queue.currentIndex == nil)
        #expect(queue.currentTrack == nil)
        #expect(queue.upNextTracks.isEmpty)
        #expect(queue.hasNext == false)
        #expect(queue.hasPrevious == false)
        #expect(queue.repeatMode == .off)
        #expect(queue.isShuffled == false)

        #expect(queue.advance(userInitiated: false) == nil)
        #expect(queue.advance(userInitiated: true) == nil)
        #expect(queue.previous(currentTime: 0) == .none)
        #expect(queue.previous(currentTime: 10) == .none)
        #expect(queue.jumpToUpNext(at: 0) == nil)

        queue.removeFromUpNext(at: 0)
        queue.moveUpNext(fromOffsets: IndexSet(integer: 0), toOffset: 1)
        #expect(queue.activeTracks.isEmpty)
        #expect(queue.currentIndex == nil)
    }

    @Test func playClampsStartingIndexAndClearsOnEmptyTracks() {
        let tracks = [makeTrack(1), makeTrack(2), makeTrack(3)]
        var queue = PlaybackQueueManager()

        let started = queue.play(tracks: tracks, startingAt: 1)
        #expect(started == tracks[1])
        #expect(queue.currentIndex == 1)
        #expect(queue.currentTrack == tracks[1])
        #expect(queue.originalTracks == tracks)
        #expect(queue.activeTracks == tracks)
        #expect(queue.upNextTracks == [tracks[2]])

        let clampedLow = queue.play(tracks: tracks, startingAt: -5)
        #expect(clampedLow == tracks[0])
        #expect(queue.currentIndex == 0)

        let clampedHigh = queue.play(tracks: tracks, startingAt: 99)
        #expect(clampedHigh == tracks[2])
        #expect(queue.currentIndex == 2)
        #expect(queue.upNextTracks.isEmpty)

        let cleared = queue.play(tracks: [])
        #expect(cleared == nil)
        #expect(queue.originalTracks.isEmpty)
        #expect(queue.activeTracks.isEmpty)
        #expect(queue.currentIndex == nil)
    }

    @Test func playWhileShuffledPinsSelectedTrackAndRestoresOriginalOnShuffleOff() {
        let tracks = [makeTrack(1), makeTrack(2), makeTrack(3), makeTrack(4)]
        var queue = PlaybackQueueManager()
        queue.toggleShuffle()
        #expect(queue.isShuffled == true)

        let started = queue.play(tracks: tracks, startingAt: 2, shuffler: { $0.reversed() })
        #expect(started == tracks[2])
        #expect(queue.currentIndex == 0)
        #expect(queue.originalTracks == tracks)
        #expect(queue.activeTracks == [tracks[2], tracks[3], tracks[1], tracks[0]])
        #expect(queue.upNextTracks == [tracks[3], tracks[1], tracks[0]])

        queue.toggleShuffle()
        #expect(queue.isShuffled == false)
        #expect(queue.activeTracks == tracks)
        #expect(queue.currentIndex == 2)
        #expect(queue.currentTrack == tracks[2])
    }

    // MARK: - Insert Next & Append

    @Test func insertNextAndAppendOnEmptyAndNonEmptyQueues() {
        let track1 = makeTrack(1)
        let track2 = makeTrack(2)
        let track3 = makeTrack(3)
        let track4 = makeTrack(4)

        var emptyInsertQueue = PlaybackQueueManager()
        emptyInsertQueue.insertNext(track1)
        #expect(emptyInsertQueue.activeTracks == [track1])
        #expect(emptyInsertQueue.originalTracks == [track1])
        #expect(emptyInsertQueue.currentIndex == 0)

        var emptyAppendQueue = PlaybackQueueManager()
        emptyAppendQueue.append(track1)
        #expect(emptyAppendQueue.activeTracks == [track1])
        #expect(emptyAppendQueue.originalTracks == [track1])
        #expect(emptyAppendQueue.currentIndex == 0)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [track1, track2], startingAt: 0)
        queue.insertNext(track3)
        queue.append(track4)

        #expect(queue.currentTrack == track1)
        #expect(queue.activeTracks == [track1, track3, track2, track4])
        #expect(queue.originalTracks == [track1, track3, track2, track4])
        #expect(queue.upNextTracks == [track3, track2, track4])
    }

    @Test func insertNextAndAppendWhileShuffledPreserveTracksWhenShuffleDisabled() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)
        let inserted = makeTrack(99)
        let appended = makeTrack(100)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t3], startingAt: 1)
        queue.toggleShuffle(using: { $0.reversed() })
        // active: [t2, t3, t1], original: [t1, t2, t3]
        #expect(queue.activeTracks == [t2, t3, t1])

        queue.insertNext(inserted)
        queue.append(appended)

        #expect(queue.activeTracks == [t2, inserted, t3, t1, appended])
        #expect(queue.originalTracks == [t1, t2, inserted, t3, appended])

        queue.toggleShuffle()
        #expect(queue.isShuffled == false)
        #expect(queue.activeTracks == [t1, t2, inserted, t3, appended])
        #expect(queue.currentIndex == 1)
        #expect(queue.currentTrack == t2)
    }

    // MARK: - Up Next Reordering, Removal & Jumping

    @Test func moveUpNextSupportsSingleMultiSelectAndGuardsBounds() {
        let t0 = makeTrack(0)
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)
        let t4 = makeTrack(4)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t0, t1, t2, t3, t4], startingAt: 1)
        // current = t1 (index 1), upNext = [t2, t3, t4]

        // Move last upNext item (t4, offset 2) to front of upNext (toOffset 0)
        queue.moveUpNext(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(queue.activeTracks == [t0, t1, t4, t2, t3])
        #expect(queue.originalTracks == [t0, t1, t4, t2, t3])
        #expect(queue.currentTrack == t1)

        // Multi-select move: move offsets {0, 2} (t4, t3) to offset 2 (after t2)
        queue.moveUpNext(fromOffsets: IndexSet([0, 2]), toOffset: 2)
        #expect(queue.upNextTracks == [t2, t4, t3])
        #expect(queue.originalTracks == [t0, t1, t2, t4, t3])

        // Out-of-bounds fromOffsets are ignored safely
        let snapshot = queue
        queue.moveUpNext(fromOffsets: IndexSet(integer: 99), toOffset: 0)
        queue.moveUpNext(fromOffsets: IndexSet(), toOffset: 0)
        #expect(queue == snapshot)

        // Out-of-bounds destination clamps cleanly without crashing
        queue.moveUpNext(fromOffsets: IndexSet(integer: 0), toOffset: 100)
        #expect(queue.upNextTracks == [t4, t3, t2])
        queue.moveUpNext(fromOffsets: IndexSet(integer: 2), toOffset: -5)
        #expect(queue.upNextTracks == [t2, t4, t3])
    }

    @Test func moveUpNextWhileShuffledDoesNotOverwriteOriginalOrder() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)
        let t4 = makeTrack(4)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t3, t4], startingAt: 0)
        queue.toggleShuffle(using: { $0.reversed() })
        // active: [t1, t4, t3, t2]
        queue.moveUpNext(fromOffsets: IndexSet(integer: 2), toOffset: 0)

        #expect(queue.activeTracks == [t1, t2, t4, t3])
        #expect(queue.originalTracks == [t1, t2, t3, t4])
    }

    @Test func removeFromUpNextAndJumpToUpNextHandleValidAndInvalidOffsets() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)
        let t4 = makeTrack(4)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t3, t4], startingAt: 0)

        // Out-of-bounds removals are ignored
        queue.removeFromUpNext(at: -1)
        queue.removeFromUpNext(at: 3)
        queue.removeFromUpNext(at: Int.max)
        #expect(queue.activeTracks == [t1, t2, t3, t4])

        // Remove offset 1 (t3)
        queue.removeFromUpNext(at: 1)
        #expect(queue.activeTracks == [t1, t2, t4])
        #expect(queue.originalTracks == [t1, t2, t4])
        #expect(queue.upNextTracks == [t2, t4])

        // Out-of-bounds jumps return nil without mutating state
        #expect(queue.jumpToUpNext(at: -1) == nil)
        #expect(queue.jumpToUpNext(at: 2) == nil)
        #expect(queue.jumpToUpNext(at: Int.max) == nil)
        #expect(queue.currentIndex == 0)

        // Valid jump to offset 1 (t4)
        let jumped = queue.jumpToUpNext(at: 1)
        #expect(jumped == t4)
        #expect(queue.currentIndex == 2)
        #expect(queue.currentTrack == t4)
        #expect(queue.upNextTracks.isEmpty)
    }

    // MARK: - Advance & Repeat Modes

    @Test func advanceUnderRepeatOffAllAndOneForNaturalAndUserInitiatedSkips() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)

        // Repeat .off
        var offQueue = PlaybackQueueManager()
        offQueue.play(tracks: [t1, t2], startingAt: 0)
        #expect(offQueue.hasNext == true)
        #expect(offQueue.advance(userInitiated: false) == t2)
        #expect(offQueue.hasNext == false)
        #expect(offQueue.advance(userInitiated: false) == nil)
        #expect(offQueue.advance(userInitiated: true) == nil)
        #expect(offQueue.currentIndex == 1)
        #expect(offQueue.currentTrack == t2)

        // Repeat .all
        var allQueue = PlaybackQueueManager()
        allQueue.play(tracks: [t1, t2], startingAt: 1)
        #expect(allQueue.cycleRepeatMode() == .all)
        #expect(allQueue.hasNext == true)
        #expect(allQueue.advance(userInitiated: false) == t1)
        #expect(allQueue.currentIndex == 0)
        #expect(allQueue.advance(userInitiated: true) == t2)
        #expect(allQueue.advance(userInitiated: true) == t1)
        #expect(allQueue.currentIndex == 0)

        // Repeat .one
        var oneQueue = PlaybackQueueManager()
        oneQueue.play(tracks: [t1, t2, t3], startingAt: 0)
        #expect(oneQueue.cycleRepeatMode() == .all)
        #expect(oneQueue.cycleRepeatMode() == .one)
        #expect(oneQueue.hasNext == true)

        // Natural track end replays current track
        #expect(oneQueue.advance(userInitiated: false) == t1)
        #expect(oneQueue.currentIndex == 0)

        // User-initiated skip advances normally
        #expect(oneQueue.advance(userInitiated: true) == t2)
        #expect(oneQueue.currentIndex == 1)
        #expect(oneQueue.hasNext == true)
        #expect(oneQueue.advance(userInitiated: true) == t3)
        #expect(oneQueue.currentIndex == 2)
        #expect(oneQueue.hasNext == false)
        #expect(oneQueue.advance(userInitiated: false) == t3)
        #expect(oneQueue.advance(userInitiated: true) == nil)
        #expect(oneQueue.currentIndex == 2)

        // Cycling back to .off
        #expect(oneQueue.cycleRepeatMode() == .off)
        #expect(oneQueue.hasNext == false)
    }

    // MARK: - Previous Track & 3-Second Threshold

    @Test func previousRespectsThreeSecondThresholdBoundaryAndNonFiniteTimes() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t3], startingAt: 2)
        #expect(PlaybackQueueManager.previousTrackRestartThreshold == 3.0)

        // Strictly above 3.0s restarts current track
        #expect(queue.previous(currentTime: 3.01) == .restartCurrent)
        #expect(queue.currentIndex == 2)

        // Exactly 3.0s goes to previous track
        #expect(queue.previous(currentTime: 3.0) == .playTrack(t2))
        #expect(queue.currentIndex == 1)

        // Non-finite and negative values do not trigger restart threshold
        #expect(queue.previous(currentTime: .nan) == .playTrack(t1))
        #expect(queue.currentIndex == 0)

        queue.play(tracks: [t1, t2], startingAt: 1)
        #expect(queue.previous(currentTime: .infinity) == .playTrack(t1))
        #expect(queue.currentIndex == 0)

        queue.play(tracks: [t1, t2], startingAt: 1)
        #expect(queue.previous(currentTime: -1.0) == .playTrack(t1))
        #expect(queue.currentIndex == 0)
    }

    @Test func previousAtFirstTrackRestartsOrWrapsUnderRepeatAll() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t3], startingAt: 0)

        // Under .off
        #expect(queue.hasPrevious == false)
        #expect(queue.previous(currentTime: 0.0) == .restartCurrent)
        #expect(queue.currentIndex == 0)

        // Under .all
        queue.cycleRepeatMode()
        #expect(queue.repeatMode == .all)
        #expect(queue.hasPrevious == true)
        // Above threshold still restarts current track instead of wrapping
        #expect(queue.previous(currentTime: 4.5) == .restartCurrent)
        #expect(queue.currentIndex == 0)
        // At/below threshold wraps to last track
        #expect(queue.previous(currentTime: 1.0) == .playTrack(t3))
        #expect(queue.currentIndex == 2)

        // Under .one at index 0 does not wrap
        queue.play(tracks: [t1, t2, t3], startingAt: 0)
        queue.cycleRepeatMode()
        #expect(queue.repeatMode == .one)
        #expect(queue.hasPrevious == false)
        #expect(queue.previous(currentTime: 0.0) == .restartCurrent)
        #expect(queue.currentIndex == 0)
    }

    // MARK: - Non-Destructive Shuffle & Duplicate Track Identity

    @Test func toggleShuffleIsNonDestructiveAndPreservesExactIndexWithDuplicates() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)

        // Duplicate t1 at index 0 and index 2
        let tracks = [t1, t2, t1, t3]
        var queue = PlaybackQueueManager()
        queue.play(tracks: tracks, startingAt: 2)
        #expect(queue.currentTrack == t1)
        #expect(queue.currentIndex == 2)

        queue.toggleShuffle(using: { $0.reversed() })
        #expect(queue.isShuffled == true)
        #expect(queue.currentIndex == 0)
        #expect(queue.activeTracks == [t1, t3, t2, t1])
        #expect(queue.originalTracks == tracks)

        // Turning shuffle off immediately restores exact index 2 (the second occurrence of t1)
        queue.toggleShuffle()
        #expect(queue.isShuffled == false)
        #expect(queue.activeTracks == tracks)
        #expect(queue.currentIndex == 2)

        // Advancing while shuffled then disabling shuffle locates the new current track accurately
        queue.toggleShuffle(using: { $0.reversed() })
        #expect(queue.advance(userInitiated: true) == t3)
        queue.toggleShuffle()
        #expect(queue.activeTracks == tracks)
        #expect(queue.currentIndex == 3)
        #expect(queue.currentTrack == t3)
    }

    @Test func removeFromUpNextWithDuplicateTracksRemovesMatchingOriginalEntry() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)

        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t1], startingAt: 0)
        queue.toggleShuffle(using: { $0 })
        // active: [t1(0), t2(1), t1(2)]
        queue.removeFromUpNext(at: 1) // removes second t1

        #expect(queue.activeTracks == [t1, t2])
        #expect(queue.originalTracks == [t1, t2])
        #expect(queue.currentIndex == 0)
    }

    @Test func equatableComparesObservableStateAcrossDifferentMutationHistories() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)
        let extra = makeTrack(99)

        var directQueue = PlaybackQueueManager()
        directQueue.play(tracks: [t1, t2, t3], startingAt: 1)

        var mutatedQueue = PlaybackQueueManager()
        mutatedQueue.play(tracks: [t1], startingAt: 0)
        mutatedQueue.append(extra)
        mutatedQueue.append(t2)
        mutatedQueue.append(t3)
        mutatedQueue.removeFromUpNext(at: 0) // removes `extra`, keeping higher internal entry IDs
        mutatedQueue.advance(userInitiated: true)

        #expect(directQueue == mutatedQueue)

        mutatedQueue.cycleRepeatMode()
        #expect(directQueue != mutatedQueue)
    }

    @Test func shuffleResilienceAgainstMalformedCustomShufflerAndDuplicateInsertedTrack() {
        let t1 = makeTrack(1)
        let t2 = makeTrack(2)
        let t3 = makeTrack(3)
        let t4 = makeTrack(4)

        // Malformed shuffler that duplicates one track and drops the others
        var queue = PlaybackQueueManager()
        queue.play(tracks: [t1, t2, t3, t4], startingAt: 0)
        queue.toggleShuffle(using: { remaining in
            guard let first = remaining.first else { return [] }
            return [first, first]
        })

        #expect(queue.isShuffled == true)
        #expect(queue.currentIndex == 0)
        #expect(queue.activeTracks.count == 4)
        #expect(queue.activeTracks == [t1, t2, t3, t4])
        #expect(queue.originalTracks == [t1, t2, t3, t4])

        queue.toggleShuffle()
        #expect(queue.activeTracks == [t1, t2, t3, t4])
        #expect(queue.currentIndex == 0)

        // Insert a duplicate of the currently playing track while shuffled, advance onto it, then unshuffle
        var duplicateQueue = PlaybackQueueManager()
        duplicateQueue.play(tracks: [t1, t2, t3], startingAt: 0)
        duplicateQueue.toggleShuffle(using: { $0.reversed() })
        // active: [t1(orig), t3, t2], original: [t1(orig), t2, t3]

        duplicateQueue.insertNext(t1)
        // active: [t1(orig), t1(inserted), t3, t2], original: [t1(orig), t1(inserted), t2, t3]
        #expect(duplicateQueue.advance(userInitiated: true) == t1)
        #expect(duplicateQueue.currentIndex == 1)

        duplicateQueue.toggleShuffle()
        #expect(duplicateQueue.isShuffled == false)
        #expect(duplicateQueue.activeTracks == [t1, t1, t2, t3])
        #expect(duplicateQueue.currentIndex == 1)
        #expect(duplicateQueue.currentTrack == t1)
    }

    // MARK: - Clear

    @Test func clearEmptiesTracksWhilePreservingRepeatAndShufflePreferences() {
        let tracks = [makeTrack(1), makeTrack(2)]
        var queue = PlaybackQueueManager()
        queue.play(tracks: tracks, startingAt: 0)
        queue.cycleRepeatMode() // .all
        queue.toggleShuffle(using: { $0.reversed() })

        queue.clear()

        #expect(queue.originalTracks.isEmpty)
        #expect(queue.activeTracks.isEmpty)
        #expect(queue.currentIndex == nil)
        #expect(queue.currentTrack == nil)
        #expect(queue.upNextTracks.isEmpty)
        #expect(queue.hasNext == false)
        #expect(queue.hasPrevious == false)
        #expect(queue.repeatMode == .all)
        #expect(queue.isShuffled == true)
    }
}
