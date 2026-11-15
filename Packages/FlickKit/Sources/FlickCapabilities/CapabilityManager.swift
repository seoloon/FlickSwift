import Foundation
import FlickCore
import AVFoundation
import os
#if os(macOS)
import AppKit
#elseif os(iOS) || os(tvOS)
import AVFAudio
import UIKit
#endif

// Capability Manager. Port of `DESK/crates/capabilities/src/lib.rs`.
//
// Probes the machine and produces a `CapabilityReport`, cached until a
// display or audio route change (observed here) or an explicit refresh.
//
// Honesty rule: a probe that cannot run yields `unknown` / `notProbed` with a
// reason, never an optimistic default.

/// Caches the capability report; re-probes on display and audio route changes.
public actor CapabilityManager {
    private let probe: @Sendable () async -> CapabilityReport
    private var cached: CapabilityReport?
    private var pending: Task<CapabilityReport, Never>?
    /// Bumped by every probe start: only the latest probe may fill the cache.
    private var generation = 0
    private var observation: Task<Void, Never>?
    /// Notes from outside the probes (the mpv engine's `decoder-list` check),
    /// in arrival order; they join every report.
    private var extraNotes: [String] = []
    private let log = Logger(subsystem: "com.seoloon.flick", category: "capabilities")

    public init(probe: @escaping @Sendable () async -> CapabilityReport = Probes.all) {
        self.probe = probe
    }

    deinit {
        observation?.cancel()
    }

    /// Cached report, probing on first use.
    public func report() async -> CapabilityReport {
        if let cached { return cached }
        if let pending { return await pending.value }
        return await refresh()
    }

    /// Re-probes everything (display / audio route changes call it too).
    public func refresh() async -> CapabilityReport {
        generation += 1
        let mine = generation
        let probe = self.probe
        let started = ContinuousClock.now
        let task = Task { await probe() }
        pending = task
        var report = await task.value
        report.notes += extraNotes
        if mine == generation {
            cached = report
            pending = nil
            let elapsed = (ContinuousClock.now - started).components
            let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
            log.info("capabilities probed elapsed_ms=\(ms) displays=\(report.displays.count) audio_devices=\(report.audio.devices.count) hw_decoders=\(report.video.hardwareDecoders.count)")
        }
        startObservingIfNeeded()
        return report
    }

    /// Adds notes produced elsewhere (the player engine, which knows what its
    /// build decodes) to the cached report and to every later one. A note
    /// already present is not repeated.
    public func add(notes: [String]) {
        let new = notes.reduce(into: [String]()) { acc, note in
            if !extraNotes.contains(note) && !acc.contains(note) { acc.append(note) }
        }
        guard !new.isEmpty else { return }
        extraNotes += new
        cached?.notes += new
    }

    /// Starts once a report is cached: before that there is nothing to invalidate.
    private func startObservingIfNeeded() {
        guard observation == nil else { return }
        let names = Self.changeNotifications
        observation = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for name in names {
                    group.addTask { [weak self] in
                        for await _ in NotificationCenter.default.notifications(named: name) {
                            guard let self else { return }
                            _ = await self.refresh()
                        }
                    }
                }
            }
        }
    }

    /// Display and audio route changes that invalidate the report, plus the
    /// HDR eligibility `DisplayProbe` reads (a TV or HDR mode switched off).
    static var changeNotifications: [Notification.Name] {
        #if os(macOS)
        [NSApplication.didChangeScreenParametersNotification, AVPlayer.eligibleForHDRPlaybackDidChangeNotification]
        #elseif os(iOS) || os(tvOS)
        // `UIScreen.didConnectNotification` / `didDisconnectNotification` are
        // deprecated since iOS 16: a screen now comes and goes with its scene.
        [
            AVAudioSession.routeChangeNotification,
            UIScene.willConnectNotification,
            UIScene.didDisconnectNotification,
            AVPlayer.eligibleForHDRPlaybackDidChangeNotification,
        ]
        #else
        []
        #endif
    }
}

/// The probes behind a `CapabilityReport`.
public enum Probes {
    /// Codecs the bundled FFmpeg (inside libmpv) decodes in software. This is
    /// a property of the engine build, verified at startup against mpv's
    /// `decoder-list` by the player. `SOFTWARE_VIDEO_CODECS` of the desktop.
    public static let softwareVideoCodecs: [VideoCodec] = [.h264, .hevc, .av1, .vp9, .vp8, .mpeg2, .mpeg4, .vc1]

    /// Probes everything. AppKit / UIKit parts run on the main actor.
    @Sendable public static func all() async -> CapabilityReport {
        var notes: [String] = []
        let system = SystemProbe.probe()
        #if os(macOS) || os(iOS) || os(tvOS)
        let (displays, displayNotes) = await MainActor.run {
            var notes: [String] = []
            let displays = DisplayProbe.probe(notes: &notes)
            return (displays, notes)
        }
        notes += displayNotes
        let audio = AudioProbe.probe(notes: &notes)
        var video = VideoProbe.probe(notes: &notes)
        #else
        // Unknown platform: report unknown so the decision engine stays
        // conservative instead of guessing.
        notes.append("Display/audio/decoder probing is not implemented on this platform; capabilities are reported as unknown.")
        let displays: [DisplayCapabilities] = []
        let audio = AudioCapabilities()
        var video = VideoCapabilities()
        #endif
        video.softwareCodecs = softwareVideoCodecs
        return CapabilityReport(system: system, displays: displays, audio: audio, video: video, probedAt: Date(), notes: notes)
    }
}

/// Audio output probing: CoreAudio on macOS (`AudioProbe+macOS.swift`),
/// AVAudioSession on iOS / tvOS (`AudioProbe+AVAudioSession.swift`).
public enum AudioProbe {}
