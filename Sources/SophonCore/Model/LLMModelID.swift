//
//  LLMModelID.swift
//  SophonCore
//

import Foundation

/// Input checks shared by the model picker, model store and downloadable catalogs.
public enum LLMModelID {
    private static let allowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-./:_~")
    private static let credentialPrefixes = ["sk-", "gsk_", "aiza", "ghp_", "github_pat_", "akia", "eyj", "xoxb-", "xoxp-"]

    /// Accept model names, including namespaced and fine-tuned IDs. Reject
    /// malformed paths and common accidentally pasted credentials. A valid ID
    /// can still be private and should not be included in a log message.
    public static func isSafeForSelection(_ id: String) -> Bool {
        guard (1 ... 256).contains(id.utf8.count), id.unicodeScalars.allSatisfy(allowedCharacters.contains) else { return false }
        return id.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { segment in
            guard !segment.isEmpty, segment != ".", segment != ".." else { return false }
            let lower = segment.lowercased()
            return !credentialPrefixes.contains(where: lower.hasPrefix)
        }
    }
}
