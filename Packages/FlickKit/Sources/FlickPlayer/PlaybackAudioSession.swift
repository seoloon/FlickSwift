import os
#if os(iOS) || os(tvOS)
import AVFAudio
#endif

/// The app's audio session while a title plays (iOS / tvOS): category
/// `.playback`, mode `.moviePlayback`, so the sound plays with the silent
/// switch on, in the background, in Picture in Picture and over AirPlay.
/// `PlayerSession` activates it before the first load and deactivates it when
/// playback stops; tests inject a recorder. The calls run off the main actor:
/// activating a session is a call into the audio server that can take time.
public protocol PlaybackAudioSession: Sendable {
    func activate() async
    func deactivate() async
}

/// `AVAudioSession.sharedInstance()` on iOS and tvOS; nothing on macOS,
/// which has no audio session.
public struct SystemPlaybackAudioSession: PlaybackAudioSession {
    public init() {}

    public func activate() async {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            Logger(subsystem: "com.seoloon.flick", category: "playback").error("audio session activation failed: \(String(describing: error), privacy: .public)")
        }
        // Multichannel routes (an AV receiver on HDMI): without this the
        // system player and mpv's AudioUnit may stay on a stereo mix. The
        // channel count itself is mpv's to set per file.
        do {
            try session.setSupportsMultichannelContent(true)
        } catch {
            Logger(subsystem: "com.seoloon.flick", category: "playback").notice("multichannel declaration failed: \(String(describing: error), privacy: .public)")
        }
        #endif
    }

    public func deactivate() async {
        #if os(iOS) || os(tvOS)
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Logger(subsystem: "com.seoloon.flick", category: "playback").notice("audio session deactivation failed: \(String(describing: error), privacy: .public)")
        }
        #endif
    }
}
