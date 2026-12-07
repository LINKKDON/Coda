import Foundation
import Testing
@testable import CodaCore

/// Pure playback-clock fixtures: no player singleton, accounts, audio devices or HTTP.
@Suite struct FavoriteSyncTriggerTests {
    private func track(_ id: Int, provider: MusicProvider = .netease) -> Track {
        let song = ProviderSong(id: id, name: "Fixture Song", artists: "Fixture Artist",
                                album: "Fixture Album", coverURL: nil, duration: 180,
                                source: ProviderSongSource(rawValue: provider.rawValue)!,
                                qqMid: provider == .qq ? "fixture-mid" : nil)
        return Track(id: id, song: song, artists: [], album: AlbumRef(id: 1, name: "Fixture Album", picUrl: nil))
    }

    @Test func aRequestedPlayOrBufferedClockDoesNotTrigger() {
        var trigger = FavoriteSyncPlaybackTrigger()
        trigger.prepare(track(1))
        #expect(!trigger.hasStarted)
        #expect(trigger.sample(position: 0, advancing: false) == nil)
        #expect(trigger.sample(position: 5, advancing: false) == nil)
        #expect(trigger.sample(position: 5, advancing: true) == nil)
        #expect(trigger.sample(position: 5, advancing: true) == nil)
        #expect(!trigger.hasStarted)
        #expect(trigger.sample(position: 5.2, advancing: true)?.id == 1)
        #expect(trigger.hasStarted)
        #expect(trigger.sample(position: 5.4, advancing: true) == nil)
    }

    @Test func seeksAndInvalidPositionsDoNotLookLikeAudioProgress() {
        var trigger = FavoriteSyncPlaybackTrigger()
        trigger.prepare(track(2))
        #expect(trigger.sample(position: .nan, advancing: true) == nil)
        #expect(trigger.sample(position: .infinity, advancing: true) == nil)
        #expect(trigger.sample(position: 0, advancing: true) == nil)
        #expect(trigger.sample(position: 40, advancing: true) == nil)
        #expect(!trigger.hasStarted)
        #expect(trigger.sample(position: 40.2, advancing: true)?.id == 2)
    }

    @Test func automaticRankedAudioSourcesKeepTheLogicalSongAndProvider() {
        var trigger = FavoriteSyncPlaybackTrigger()
        let original = track(3)
        trigger.prepare(original)
        trigger.prepare(track(-31, provider: .qq), preservingOrigin: true)
        trigger.prepare(track(-32, provider: .kugou), preservingOrigin: true)
        #expect(trigger.originalTrack?.id == original.id)
        #expect(trigger.originalTrack?.provider == .netease)
        #expect(trigger.sample(position: 0, advancing: true) == nil)
        let event = trigger.sample(position: 0.2, advancing: true)
        #expect(event?.id == original.id)
        #expect(event?.provider == .netease)
    }

    @Test func selectingTheSameActualVersionAnewDoesNotReuseAnOldOrigin() {
        var trigger = FavoriteSyncPlaybackTrigger()
        let actual = track(-41, provider: .qq)
        trigger.prepare(track(4))
        trigger.prepare(actual, preservingOrigin: true)
        trigger.prepare(actual) // explicit user selection, not an automatic fallback
        #expect(trigger.originalTrack?.id == actual.id)
        #expect(trigger.originalTrack?.provider == .qq)
        #expect(trigger.sample(position: 0, advancing: true) == nil)
        #expect(trigger.sample(position: 0.2, advancing: true)?.id == actual.id)
    }

    @Test func pauseResumeRequiresFreshProgressAndAccountResetClearsIdentity() {
        var trigger = FavoriteSyncPlaybackTrigger()
        trigger.prepare(track(5))
        _ = trigger.sample(position: 0, advancing: true)
        #expect(trigger.sample(position: 0.2, advancing: true)?.id == 5)
        trigger.suspend()
        #expect(trigger.originalTrack?.id == 5)
        #expect(!trigger.hasStarted)
        #expect(trigger.sample(position: 0.2, advancing: true) == nil)
        #expect(trigger.sample(position: 0.4, advancing: true)?.id == 5)
        trigger.clear()
        #expect(trigger.originalTrack == nil)
        #expect(!trigger.hasStarted)
        #expect(trigger.sample(position: 1, advancing: true) == nil)
        #expect(trigger.sample(position: 1.2, advancing: true) == nil)
    }

    @Test func aSuccessfulLikeMayUseOnlyTheActuallyPlayingVersion() {
        var trigger = FavoriteSyncPlaybackTrigger()
        let actual = track(-61, provider: .qq)
        trigger.prepare(track(6))
        trigger.prepare(actual, preservingOrigin: true)
        #expect(trigger.likeSource(track: actual, trackID: actual.id, advancing: true) == nil)
        _ = trigger.sample(position: 0, advancing: true)
        _ = trigger.sample(position: 0.2, advancing: true)
        #expect(trigger.likeSource(track: actual, trackID: actual.id, advancing: true)?.provider == .qq)
        #expect(trigger.likeSource(track: actual, trackID: 999, advancing: true) == nil)
        #expect(trigger.likeSource(track: actual, trackID: actual.id, advancing: false) == nil)
        #expect(trigger.likeSource(track: nil, trackID: actual.id, advancing: true) == nil)
        #expect(trigger.originalTrack?.id == 6) // audio-origin tracking is not rewritten
        trigger.suspend()
        #expect(trigger.likeSource(track: actual, trackID: actual.id, advancing: true) == nil)
    }

    @Test func unlikeActualAudioRevokesItsLogicalFanoutButOtherRowsDoNot() {
        var trigger = FavoriteSyncPlaybackTrigger()
        let actual = track(-71, provider: .qq)
        trigger.prepare(track(7))
        trigger.prepare(actual, preservingOrigin: true)
        #expect(trigger.unlikeTrackIDs(requestedID: actual.id, currentTrack: actual) == Set([7, actual.id]))
        #expect(trigger.unlikeTrackIDs(requestedID: 800, currentTrack: actual) == Set([800]))
        #expect(trigger.unlikeTrackIDs(requestedID: actual.id, currentTrack: nil) == Set([actual.id]))
        trigger.clear()
        #expect(trigger.unlikeTrackIDs(requestedID: actual.id, currentTrack: actual) == Set([actual.id]))
    }
}
