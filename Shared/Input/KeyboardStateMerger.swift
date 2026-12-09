//
//  KeyboardStateMerger.swift
//  neara
//
//  Created by Helloyunho on 12/2/26.
//

import Foundation

struct KeyboardStateMerger: Equatable, Sendable {
    // MARK: - Properties

    private(set) var physical: KeyboardInput = .released

    private(set) var virtualModifiers: UInt8 = 0
    private(set) var virtualKeys: Set<UInt8> = []
    private(set) var virtualFn = false
    private(set) var rowModifiers: UInt8 = 0
    private(set) var rowKeys: Set<UInt8> = []
    private(set) var rowFn = false

    var snapshot: KeyboardInput {
        KeyboardInput(
            modifiers: physical.modifiers | virtualModifiers | rowModifiers,

            keys: physical.keys.union(virtualKeys).union(rowKeys),
            fnPressed: physical.fnPressed || virtualFn || rowFn)
    }

    // MARK: - Methods

    mutating func setVirtualFn(_ pressed: Bool) { virtualFn = pressed }

    mutating func setVirtualModifiers(_ modifiers: UInt8) { virtualModifiers = modifiers }

    mutating func setVirtualKeys(_ keys: Set<UInt8>) { virtualKeys = keys }

    mutating func setPhysical(_ input: KeyboardInput) { physical = input }

    mutating func releasePhysical() { physical = .released }

    mutating func setRow(modifiers: UInt8, fn: Bool, keys: Set<UInt8>) {
        rowModifiers = modifiers
        rowFn = fn
        rowKeys = keys
    }

    /// Releases virtual modifier bits and virtual Fn.
    /// Fn is grouped with modifiers because it is
    /// held like one and must never outlive them.
    mutating func releaseVirtualModifiers() {
        virtualModifiers = 0
        virtualFn = false
    }

    mutating func releaseVirtualKeys() { virtualKeys.removeAll() }

    mutating func releaseVirtual() {
        releaseVirtualModifiers()
        releaseVirtualKeys()
        virtualFn = false
    }

    mutating func releaseRow() {
        rowModifiers = 0
        rowFn = false
        rowKeys.removeAll()
    }

    mutating func releaseAll() {
        releasePhysical()
        releaseVirtual()
        releaseRow()
    }

    mutating func setVirtualSnapshot(_ snapshot: OnScreenKeyboardSnapshot) {
        setVirtualKeys(snapshot.keys)
        setVirtualModifiers(snapshot.modifiers)
        setVirtualFn(snapshot.fnPressed)
    }
}
