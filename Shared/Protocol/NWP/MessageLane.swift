//
//  MessageLane.swift
//  neara
//
//  Created by Helloyunho on 12/5/26.
//

import Foundation

/// Which part of a QUIC session connection a message travels on.
///
/// Separate lanes keep a lost packet from holding up unrelated traffic:
/// input never waits behind video, and a late video frame can be
/// skipped without stalling anything else.
nonisolated enum MessageLane: Equatable, Sendable {
    /// The bidirectional stream the iPad opens first: session control.
    case control

    /// The iPad's one-way stream for touch, keyboard, mouse, stylus and gamepads.
    case input

    /// A new one-way stream per frame from the Mac.
    case video

    /// QUIC datagrams from the Mac.
    case audio

    /// QUIC datagrams from the iPad: its microphone.
    case microphone

    init(_ type: MessageType) {
        switch type {
        case .touchInput, .stylusInput, .mouseInput, .keyboardInput, .gamepadInput: self = .input
        case .videoFrame, .videoConfiguration: self = .video
        case .audioFrame: self = .audio
        case .microphoneFrame: self = .microphone
        default: self = .control
        }
    }

    /// The lane of an already serialized message, read from the type
    /// byte that follows the 4-byte magic and 1-byte version.
    static func of(serialized data: Data) -> MessageLane? {
        StreamMessage.messageType(ofSerialized: data).map(MessageLane.init)
    }
}
