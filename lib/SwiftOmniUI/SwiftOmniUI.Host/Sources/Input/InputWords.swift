//
//  InputWords.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/6.
//

@_spi(Host) import SwiftOmniUICore

/// The words a user types, kept to their bound and found by their characters, the same on every host.
/// Design: docs/design/host/runtime.md#typed-words
@_spi(Host) public enum InputWords {
    /// `words` cut to their first `bound` characters, where they run past it; nil where they fit, or there is no
    /// bound.
    public static func cut(_ words: String, toBound bound: Int?) -> String? {
        guard let bound, words.count > bound else { return nil }
        return String(words.prefix(max(0, bound)))
    }

    /// What a field holds of the words the user left in it: in the field's case, then cut to its bound; nil where it
    /// holds them as they were typed.
    public static func held(_ typed: String, in textCase: TextCase?, toBound bound: Int?) -> String? {
        let cased = (textCase ?? .none).applied(to: typed)
        let held = cut(cased, toBound: bound) ?? cased
        return held == typed ? nil : held
    }

    /// What of `inserted` goes in beside `held`, where a toolkit asks before it inserts: in the field's case, then its
    /// first characters that fit within `bound`; nil where it goes in as typed.
    public static func fitting(
        _ inserted: String, beside held: String, in textCase: TextCase? = nil, toBound bound: Int?
    ) -> String? {
        let cased = (textCase ?? .none).applied(to: inserted)
        let fits = bound.map { held.count + cased.count > $0 ? String(cased.prefix(max(0, $0 - held.count))) : cased }
        let going = fits ?? cased
        return going == inserted ? nil : going
    }

    /// A selection of `length` characters from the `start`th, in the UTF-16 units a toolkit counts in, each end
    /// kept within `words`.
    public static func utf16Selection(start: Int, length: Int, in words: String) -> (start: Int, length: Int) {
        func units(_ characters: Int) -> Int {
            words.prefix(max(0, characters)).utf16.count
        }
        let from = units(start)
        return (from, units(max(0, start) + max(0, length)) - from)
    }

    /// The inverse of `utf16Selection`: turns a toolkit's UTF-16 `(start, length)` selection back into Swift
    /// `Character` offsets, each end clamped within `words`.
    public static func characterSelection(utf16Start: Int, utf16Length: Int, in words: String) -> (start: Int, length: Int) {
        let total = words.utf16.count
        let clampedStart = min(max(0, utf16Start), total)
        let clampedEnd = min(max(clampedStart, clampedStart + max(0, utf16Length)), total)
        let startIndex = words.utf16.index(words.utf16.startIndex, offsetBy: clampedStart)
        let endIndex = words.utf16.index(words.utf16.startIndex, offsetBy: clampedEnd)
        let charStart = words.distance(from: words.startIndex, to: words.index(roundedDown: startIndex))
        let charEnd = words.distance(from: words.startIndex, to: words.index(roundedDown: endIndex))
        return (charStart, max(0, charEnd - charStart))
    }

    /// A selection of `length` characters from the `start`th, in Unicode scalar offsets (as GTK `GtkTextIter` counts).
    public static func scalarSelection(start: Int, length: Int, in words: String) -> (start: Int, length: Int) {
        func scalars(_ characters: Int) -> Int {
            words.prefix(max(0, characters)).unicodeScalars.count
        }
        let from = scalars(start)
        return (from, scalars(max(0, start) + max(0, length)) - from)
    }

    /// The inverse of `scalarSelection`: turns GTK's Unicode scalar `(start, length)` back into Swift `Character` offsets.
    public static func characterSelection(scalarStart: Int, scalarLength: Int, in words: String) -> (start: Int, length: Int) {
        let total = words.unicodeScalars.count
        let clampedStart = min(max(0, scalarStart), total)
        let clampedEnd = min(max(clampedStart, clampedStart + max(0, scalarLength)), total)
        let startIndex = words.unicodeScalars.index(words.unicodeScalars.startIndex, offsetBy: clampedStart)
        let endIndex = words.unicodeScalars.index(words.unicodeScalars.startIndex, offsetBy: clampedEnd)
        let charStart = words.distance(from: words.startIndex, to: words.index(roundedDown: startIndex))
        let charEnd = words.distance(from: words.startIndex, to: words.index(roundedDown: endIndex))
        return (charStart, max(0, charEnd - charStart))
    }
}

private extension String {
    func index(roundedDown index: String.Index) -> String.Index {
        if index == endIndex { return endIndex }
        if let exact = index.samePosition(in: self) { return exact }
        var cursor = index
        while cursor > startIndex {
            cursor = utf8.index(before: cursor)
            if let exact = cursor.samePosition(in: self) { return exact }
        }
        return startIndex
    }
}
