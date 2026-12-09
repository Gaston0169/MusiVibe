import Foundation

/// Pure, deterministic Up Next queue state machine supporting non-destructive shuffle,
/// repeat modes, Apple Music 3-second previous-track restart semantics, and reordering.
struct PlaybackQueueManager: Equatable, Sendable {
    /// Elapsed time threshold (in seconds) above which "Previous" restarts the current track.
    static let previousTrackRestartThreshold: TimeInterval = 3.0

    /// Outcome of a "Previous" transport request.
    enum PreviousAction: Equatable, Sendable {
        case restartCurrent
        case playTrack(Track)
        case none
    }

    private struct QueueEntry: Equatable, Sendable {
        let id: Int
        let track: Track
    }

    private var originalEntries: [QueueEntry] = []
    private var activeEntries: [QueueEntry] = []
    private var nextEntryID: Int = 0

    /// Unshuffled queue order preserved across shuffle toggles.
    private(set) var originalTracks: [Track] = []
    /// Active playback order (equal to `originalTracks` when `isShuffled == false`).
    private(set) var activeTracks: [Track] = []
    /// Index of the currently selected track in `activeTracks`, or `nil` when empty.
    private(set) var currentIndex: Int?
    /// Current repeat mode.
    private(set) var repeatMode: RepeatMode = .off
    /// Whether playback order is currently shuffled.
    private(set) var isShuffled: Bool = false

    init() {}

    static func == (lhs: PlaybackQueueManager, rhs: PlaybackQueueManager) -> Bool {
        lhs.originalTracks == rhs.originalTracks
            && lhs.activeTracks == rhs.activeTracks
            && lhs.currentIndex == rhs.currentIndex
            && lhs.repeatMode == rhs.repeatMode
            && lhs.isShuffled == rhs.isShuffled
    }

    /// The currently active track, if any.
    var currentTrack: Track? {
        guard let currentIndex, activeTracks.indices.contains(currentIndex) else {
            return nil
        }
        return activeTracks[currentIndex]
    }

    /// Upcoming tracks strictly after `currentIndex`.
    var upNextTracks: [Track] {
        guard let currentIndex, currentIndex + 1 < activeTracks.count else {
            return []
        }
        return Array(activeTracks[(currentIndex + 1)...])
    }

    /// Whether a next track (or repeat loop target) is available.
    var hasNext: Bool {
        guard let currentIndex, activeTracks.indices.contains(currentIndex) else {
            return false
        }
        if currentIndex + 1 < activeTracks.count {
            return true
        }
        switch repeatMode {
        case .off:
            return false
        case .all, .one:
            return true
        }
    }

    /// Whether a previous track (or repeat-all wrap target) is available.
    var hasPrevious: Bool {
        guard let currentIndex, activeTracks.indices.contains(currentIndex) else {
            return false
        }
        return currentIndex > 0 || repeatMode == .all
    }

    /// Replaces the queue with `tracks`, starting at `index` (clamped to valid bounds).
    /// When `isShuffled` is enabled, pins the selected track at index `0` and shuffles the rest.
    @discardableResult
    mutating func play(
        tracks: [Track],
        startingAt index: Int = 0,
        shuffler: (([Track]) -> [Track])? = nil
    ) -> Track? {
        guard !tracks.isEmpty else {
            clear()
            return nil
        }

        let clampedIndex = min(max(index, 0), tracks.count - 1)
        nextEntryID = 0
        let entries = tracks.map { makeEntry(for: $0) }
        originalEntries = entries

        if isShuffled {
            let selected = entries[clampedIndex]
            var remaining = entries
            remaining.remove(at: clampedIndex)
            let shuffledRemaining = shuffleEntries(remaining, using: shuffler)
            activeEntries = [selected] + shuffledRemaining
            currentIndex = 0
        } else {
            activeEntries = entries
            currentIndex = clampedIndex
        }

        syncTrackSnapshots()
        return currentTrack
    }

    /// Inserts `track` immediately after the currently playing track (or starts a single-track queue if empty).
    mutating func insertNext(_ track: Track) {
        let newEntry = makeEntry(for: track)

        guard let currentIndex, activeEntries.indices.contains(currentIndex) else {
            originalEntries = [newEntry]
            activeEntries = [newEntry]
            self.currentIndex = 0
            syncTrackSnapshots()
            return
        }

        let currentEntry = activeEntries[currentIndex]
        activeEntries.insert(newEntry, at: currentIndex + 1)

        if isShuffled {
            if let anchorIndex = originalEntries.firstIndex(where: { $0.id == currentEntry.id }) {
                originalEntries.insert(newEntry, at: anchorIndex + 1)
            } else {
                originalEntries.append(newEntry)
            }
        } else {
            originalEntries.insert(newEntry, at: currentIndex + 1)
        }

        syncTrackSnapshots()
    }

    /// Appends `track` to the end of the queue (or starts a single-track queue if empty).
    mutating func append(_ track: Track) {
        let newEntry = makeEntry(for: track)

        guard let currentIndex, activeEntries.indices.contains(currentIndex) else {
            originalEntries = [newEntry]
            activeEntries = [newEntry]
            self.currentIndex = 0
            syncTrackSnapshots()
            return
        }

        activeEntries.append(newEntry)
        originalEntries.append(newEntry)
        syncTrackSnapshots()
    }

    /// Reorders entries strictly within `upNextTracks` without importing `SwiftUI`.
    /// Syncs `originalTracks` when shuffle is disabled; out-of-bounds offsets are safely ignored.
    mutating func moveUpNext(fromOffsets: IndexSet, toOffset: Int) {
        guard let currentIndex, currentIndex + 1 < activeEntries.count else {
            return
        }

        let upNextStart = currentIndex + 1
        var upNext = Array(activeEntries[upNextStart...])
        let previousIDs = upNext.map(\.id)
        Self.moveElements(&upNext, fromOffsets: fromOffsets, toOffset: toOffset)

        guard upNext.map(\.id) != previousIDs else {
            return
        }

        activeEntries.replaceSubrange(upNextStart..., with: upNext)
        if !isShuffled {
            originalEntries = activeEntries
        }
        syncTrackSnapshots()
    }

    /// Removes the entry at `offset` within `upNextTracks` (and its counterpart in `originalTracks`).
    /// Safely ignores out-of-bounds offsets.
    mutating func removeFromUpNext(at offset: Int) {
        guard let currentIndex, activeEntries.indices.contains(currentIndex) else {
            return
        }

        let upNextCount = activeEntries.count - (currentIndex + 1)
        guard offset >= 0, offset < upNextCount else {
            return
        }

        let targetIndex = currentIndex + 1 + offset
        let removed = activeEntries.remove(at: targetIndex)
        if let originalIndex = originalEntries.firstIndex(where: { $0.id == removed.id }) {
            originalEntries.remove(at: originalIndex)
        }
        syncTrackSnapshots()
    }

    /// Advances playback directly to the item at `offset` within `upNextTracks`.
    /// Returns `nil` without modifying state if `offset` is out of bounds.
    @discardableResult
    mutating func jumpToUpNext(at offset: Int) -> Track? {
        guard let currentIndex, activeEntries.indices.contains(currentIndex) else {
            return nil
        }

        let upNextCount = activeEntries.count - (currentIndex + 1)
        guard offset >= 0, offset < upNextCount else {
            return nil
        }

        self.currentIndex = currentIndex + 1 + offset
        return currentTrack
    }

    /// Advances to the next track according to `repeatMode` and whether the skip was user-initiated.
    @discardableResult
    mutating func advance(userInitiated: Bool) -> Track? {
        guard let currentIndex, activeTracks.indices.contains(currentIndex) else {
            return nil
        }

        if !userInitiated && repeatMode == .one {
            return currentTrack
        }

        if currentIndex + 1 < activeTracks.count {
            self.currentIndex = currentIndex + 1
            return currentTrack
        }

        if repeatMode == .all && !activeTracks.isEmpty {
            self.currentIndex = 0
            return currentTrack
        }

        return nil
    }

    /// Evaluates a "Previous" action using the 3-second restart threshold.
    mutating func previous(currentTime: TimeInterval) -> PreviousAction {
        guard let currentIndex, activeTracks.indices.contains(currentIndex) else {
            return .none
        }

        if currentTime.isFinite && currentTime > Self.previousTrackRestartThreshold {
            return .restartCurrent
        }

        if currentIndex > 0 {
            self.currentIndex = currentIndex - 1
            return .playTrack(activeTracks[currentIndex - 1])
        }

        if repeatMode == .all && !activeTracks.isEmpty {
            let lastIndex = activeTracks.count - 1
            self.currentIndex = lastIndex
            return .playTrack(activeTracks[lastIndex])
        }

        return .restartCurrent
    }

    /// Toggles shuffle mode non-destructively.
    /// Turning ON pins the current track at index `0` and shuffles the remaining tracks.
    /// Turning OFF restores `originalTracks` and locates the exact current track index.
    mutating func toggleShuffle(using shuffler: (([Track]) -> [Track])? = nil) {
        isShuffled.toggle()

        guard let currentIndex, activeEntries.indices.contains(currentIndex) else {
            return
        }

        let currentEntry = activeEntries[currentIndex]

        if isShuffled {
            var remaining = originalEntries
            if let originalIndex = remaining.firstIndex(where: { $0.id == currentEntry.id }) {
                remaining.remove(at: originalIndex)
            }
            let shuffledRemaining = shuffleEntries(remaining, using: shuffler)
            activeEntries = [currentEntry] + shuffledRemaining
            self.currentIndex = 0
        } else {
            activeEntries = originalEntries
            self.currentIndex = originalEntries.firstIndex(where: { $0.id == currentEntry.id }) ?? 0
        }

        syncTrackSnapshots()
    }

    /// Cycles `repeatMode` through `.off` -> `.all` -> `.one` -> `.off` and returns the new mode.
    @discardableResult
    mutating func cycleRepeatMode() -> RepeatMode {
        repeatMode = repeatMode.next()
        return repeatMode
    }

    /// Clears all tracks and resets `currentIndex` to `nil` while preserving `repeatMode` and `isShuffled`.
    mutating func clear() {
        originalEntries.removeAll()
        activeEntries.removeAll()
        originalTracks.removeAll()
        activeTracks.removeAll()
        currentIndex = nil
        nextEntryID = 0
    }

    // MARK: - Private Helpers

    private mutating func makeEntry(for track: Track) -> QueueEntry {
        let entry = QueueEntry(id: nextEntryID, track: track)
        nextEntryID += 1
        return entry
    }

    private mutating func syncTrackSnapshots() {
        originalTracks = originalEntries.map(\.track)
        activeTracks = activeEntries.map(\.track)
    }

    private func shuffleEntries(
        _ entries: [QueueEntry],
        using shuffler: (([Track]) -> [Track])?
    ) -> [QueueEntry] {
        guard entries.count > 1 else {
            return entries
        }

        guard let shuffler else {
            return entries.shuffled()
        }

        let shuffledTracks = shuffler(entries.map(\.track))
        var buckets: [Track: [QueueEntry]] = [:]
        for entry in entries {
            buckets[entry.track, default: []].append(entry)
        }

        var matched: [QueueEntry] = []
        matched.reserveCapacity(entries.count)
        for track in shuffledTracks {
            if var bucket = buckets[track], !bucket.isEmpty {
                matched.append(bucket.removeFirst())
                buckets[track] = bucket
            }
        }

        // Preserve queue integrity if a custom shuffler omitted any entries.
        for entry in entries {
            if var bucket = buckets[entry.track],
               let remainingIndex = bucket.firstIndex(where: { $0.id == entry.id }) {
                matched.append(bucket.remove(at: remainingIndex))
                buckets[entry.track] = bucket
            }
        }

        return matched
    }

    /// Reorders `elements` using exact `SwiftUI.RangeReplaceableCollection.move(fromOffsets:toOffset:)`
    /// semantics without importing `SwiftUI`, safely guarding invalid or out-of-bounds offsets.
    private static func moveElements<Element>(
        _ elements: inout [Element],
        fromOffsets: IndexSet,
        toOffset: Int
    ) {
        guard !elements.isEmpty, !fromOffsets.isEmpty else {
            return
        }

        let validOffsets = Set(fromOffsets.filter { $0 >= 0 && $0 < elements.count })
        guard !validOffsets.isEmpty else {
            return
        }

        let clampedDestination = min(max(toOffset, 0), elements.count)
        var removedBeforeDestination = 0
        var moved: [Element] = []
        moved.reserveCapacity(validOffsets.count)
        var remaining: [Element] = []
        remaining.reserveCapacity(elements.count - validOffsets.count)

        for (index, element) in elements.enumerated() {
            if validOffsets.contains(index) {
                if index < clampedDestination {
                    removedBeforeDestination += 1
                }
                moved.append(element)
            } else {
                remaining.append(element)
            }
        }

        let insertionIndex = min(
            max(clampedDestination - removedBeforeDestination, 0),
            remaining.count
        )
        remaining.insert(contentsOf: moved, at: insertionIndex)
        elements = remaining
    }
}
