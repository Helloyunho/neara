//
//  Check.swift
//  neara
//
//  Created by Helloyunho on 12/10/26.
//

/// Thrown by `check` so a failed assertion stops the test and names what broke.
struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

/// Throws when `condition` is false, naming `description` in the failure.
func check(_ condition: Bool, _ description: String) throws {
    guard condition else { throw CheckFailure(description: description) }
}
