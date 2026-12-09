//
//  KeyboardStateMergerTest.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//
import Foundation
import Testing

@testable import neara_Server

@Suite struct KeyboardStateMergerTest {
    enum TestError: Error {
        case failed(String)
    }

    @Test func run() throws {
        try Self.runSuite()
    }

    private static func runSuite() throws {
        func check(
            _ condition: Bool,
            _ name: String
        ) throws {
            guard condition else {
                throw TestError.failed(name)
            }

            print("[KeyboardMerge] PASS:", name)
        }

        var merger = KeyboardStateMerger()

        try check(
            merger.snapshot == .released,
            "Initial released state"
        )

        merger.setVirtualModifiers(0x08)

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x08,
                    keys: []
                ),
            "Virtual Command"
        )

        merger.setPhysical(
            KeyboardInput(
                modifiers: 0,
                keys: [0x2B]
            )
        )

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x08,
                    keys: [0x2B]
                ),
            "Virtual Command + physical Tab"
        )

        merger.releasePhysical()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x08,
                    keys: []
                ),
            "Physical release preserves virtual modifier"
        )

        merger.setPhysical(
            KeyboardInput(
                modifiers: 0x02,
                keys: [0x04]
            )
        )

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x0A,
                    keys: [0x04]
                ),
            "Physical Shift + virtual Command"
        )

        merger.releaseVirtual()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x02,
                    keys: [0x04]
                ),
            "Virtual release preserves physical state"
        )

        merger.setVirtualModifiers(0x02)

        merger.releasePhysical()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x02,
                    keys: []
                ),
            "Overlapping modifier ownership"
        )

        merger.releaseVirtual()

        try check(
            merger.snapshot == .released,
            "Both modifier owners released"
        )

        merger.setVirtualModifiers(0x0F)

        merger.setPhysical(
            KeyboardInput(
                modifiers: 0xF0,
                keys: [0x04, 0x06]
            )
        )

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0xFF,
                    keys: [0x04, 0x06]
                ),
            "All eight modifier bits preserved"
        )

        merger.releaseAll()

        try check(
            merger.snapshot == .released,
            "Emergency release-all"
        )

        merger.releaseAll()

        // Virtual ordinary keys.
        merger.setVirtualKeys([0x04])

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0,
                    keys: [0x04]
                ),
            "Virtual ordinary key"
        )

        // Combine independent sources.
        merger.setPhysical(
            KeyboardInput(
                modifiers: 0,
                keys: [0x05]
            )
        )

        try check(
            merger.snapshot.keys == [0x04, 0x05],
            "Physical and virtual key union"
        )

        // Both sources hold A.
        merger.setPhysical(
            KeyboardInput(
                modifiers: 0,
                keys: [0x04]
            )
        )

        try check(
            merger.snapshot.keys == [0x04],
            "Duplicate usage deduplicated"
        )

        merger.releasePhysical()

        try check(
            merger.snapshot.keys == [0x04],
            "Physical release preserves virtual A"
        )

        // Test the reverse ownership direction.
        merger.setPhysical(
            KeyboardInput(
                modifiers: 0x02,
                keys: [0x04]
            )
        )

        merger.releaseVirtualKeys()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x02,
                    keys: [0x04]
                ),
            "Virtual release preserves physical A"
        )

        // All three sources working together.
        merger.setVirtualKeys([0x05])
        merger.setVirtualModifiers(0x08)

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x0A,
                    keys: [0x04, 0x05]
                ),
            "Physical keys, virtual keys and modifiers"
        )

        // Releasing virtual modifiers must not
        // release virtual ordinary keys.
        merger.releaseVirtualModifiers()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x02,
                    keys: [0x04, 0x05]
                ),
            "Independent virtual modifier release"
        )

        merger.setVirtualModifiers(0x08)
        merger.releaseVirtualKeys()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x0A,
                    keys: [0x04]
                ),
            "Independent virtual ordinary key release"
        )

        // Release the complete virtual source.
        merger.setVirtualKeys([0x05])
        merger.releaseVirtual()

        try check(
            merger.snapshot
                == KeyboardInput(
                    modifiers: 0x02,
                    keys: [0x04]
                ),
            "Virtual release preserves physical state"
        )

        // Combined protocol limit.
        merger.releaseAll()

        merger.setPhysical(
            KeyboardInput(
                modifiers: 0,
                keys: Set(UInt8(0x04)...UInt8(0x13))
            )
        )

        merger.setVirtualKeys(
            Set(UInt8(0x14)...UInt8(0x23))
        )

        try check(
            merger.snapshot.keys.count == 32 && merger.snapshot.isValid,
            "Maximum combined key count"
        )

        merger.setVirtualKeys(
            Set(UInt8(0x14)...UInt8(0x24))
        )

        try check(
            merger.snapshot.keys.count == 33 && !merger.snapshot.isValid,
            "Excessive combined state detected"
        )

        // Complete reset.
        merger.releaseAll()

        try check(
            merger.physical == .released && merger.virtualModifiers == 0
                && merger.virtualKeys.isEmpty
                && merger.snapshot == .released,
            "All three sources released"
        )

        var m = KeyboardStateMerger()
        m.setVirtualFn(true)
        try check(m.snapshot.fnPressed, "Virtual Fn alone sets Fn")

        m.setPhysical(KeyboardInput(modifiers: 0, keys: [], fnPressed: true))
        m.releaseVirtual()
        try check(m.snapshot.fnPressed, "Physical Fn survives virtual release")

        m.setVirtualFn(true)
        m.releasePhysical()
        try check(m.snapshot.fnPressed, "Virtual Fn survives physical release")

        m.releaseVirtualModifiers()
        try check(!m.snapshot.fnPressed, "releaseVirtualModifiers clears virtual Fn")

        m.setVirtualFn(true)
        m.releaseAll()
        try check(m.snapshot == .released, "releaseAll clears Fn")

        m.setVirtualSnapshot(
            OnScreenKeyboardSnapshot(keys: [0x50], modifiers: 0, fnPressed: true))
        try check(
            m.snapshot.fnPressed && m.snapshot.keys == [0x50],
            "Virtual snapshot carries Fn + key")

        m.releaseVirtual()
        try check(m.snapshot == .released, "releaseVirtual clears Fn")

        try check(
            !OnScreenKeyboardSnapshot.released.fnPressed,
            "Released on-screen snapshot has no Fn")

        var tracker = OnScreenKeyboardTracker<Int>()
        try check(!tracker.snapshot.fnPressed, "Idle tracker has no Fn")
        tracker.begin(1, usage: 0x04)
        try check(!tracker.snapshot.fnPressed, "Ordinary key does not set Fn")
        tracker.begin(2, action: .fn)
        tracker.begin(3, action: .fn)
        try check(tracker.snapshot.fnPressed, "Fn touch sets Fn")
        tracker.end(2)
        try check(tracker.snapshot.fnPressed, "Fn held until last owning touch ends")
        tracker.end(3)
        try check(
            !tracker.snapshot.fnPressed && tracker.snapshot.keys == [0x04],
            "Fn released, key kept")
        tracker.begin(4, action: .fn)
        tracker.reset()
        try check(tracker.snapshot == .released, "Tracker reset releases Fn")

        // MARK: - Row layer

        var rowMerger = KeyboardStateMerger()
        rowMerger.setVirtualSnapshot(
            OnScreenKeyboardSnapshot(
                keys: [0x04],
                modifiers: 0x02,
                fnPressed: false
            )
        )
        rowMerger.setRow(
            modifiers: 0x08,
            fn: true,
            keys: [0x2B]
        )
        try check(
            rowMerger.snapshot
                == KeyboardInput(
                    modifiers: 0x0A,
                    keys: [0x04, 0x2B],
                    fnPressed: true
                ),
            "rowLayerOrsWhileOverlayOwns"
        )

        rowMerger.releaseVirtual()
        try check(
            rowMerger.snapshot
                == KeyboardInput(
                    modifiers: 0x08,
                    keys: [0x2B],
                    fnPressed: true
                ),
            "releaseVirtual preserves row layer"
        )

        rowMerger.releaseAll()
        try check(
            rowMerger.snapshot == .released && rowMerger.rowModifiers == 0 && !rowMerger.rowFn
                && rowMerger.rowKeys.isEmpty,
            "releaseAllClearsRow"
        )

        print("[KeyboardMerge] ALL CHECKS PASSED")
    }
}
