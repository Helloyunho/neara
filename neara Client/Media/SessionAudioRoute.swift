//
//  SessionAudioRoute.swift
//  neara Client
//
//  Created by Helloyunho on 12/8/26.
//

import AVFoundation

/// The single owner of the iPad's audio session category.
///
/// Playback of the Mac's audio and capture of the microphone share one
/// `AVAudioSession`, so whichever starts last must not clobber the other's
/// category. Both go through `apply()`, which derives the category from
/// whether the microphone is currently being captured.
@MainActor enum SessionAudioRoute {
    // MARK: - Properties

    private(set) static var isMicrophoneActive = false

    // MARK: - Methods

    static func setMicrophoneActive(_ active: Bool) throws {
        isMicrophoneActive = active

        try apply()
    }

    /// `.voiceChat` turns on the system echo canceller, so the Mac's audio
    /// playing out of the iPad speaker is not fed back into the microphone.
    static func apply() throws {
        let session = AVAudioSession.sharedInstance()

        if isMicrophoneActive {
            try session.setCategory(
                .playAndRecord, mode: .voiceChat, options: [.mixWithOthers, .defaultToSpeaker])
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        } else {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }

        try? session.setPreferredIOBufferDuration(0.010)
    }
}
