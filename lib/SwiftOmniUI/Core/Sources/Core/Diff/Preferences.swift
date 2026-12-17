//
//  Preferences.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/4.
//

// What `.preference` writes onto a node and what `.onPreferenceChange` watches.
// Design: docs/design/core/identity-and-diffing.md#preferences

/// One preference key's workings with its type erased.
struct PreferenceKeyBox {
    /// The key's identity - `ObjectIdentifier(K.self)`.
    let key: ObjectIdentifier

    /// `K.defaultValue`, made fresh each ask.
    let makeDefault: () -> Any

    /// `K.reduce(&value, next)` on `Any` carriers.
    let reduce: (inout Any, () -> Any) -> Void

    /// Whether two answers agree, where the type can say.
    let same: (Any, Any) -> Bool

    /// The box of `K`.
    init<K: PreferenceKey>(_: K.Type) {
        key = ObjectIdentifier(K.self)
        makeDefault = { K.defaultValue }
        reduce = { value, next in
            // swiftlint:disable:next force_cast
            var typed = value as! K.Value
            // Drop the existential's reference before mutating so CoW collections
            // (Array/Dictionary/Set) stay uniquely referenced and append in O(1).
            value = ()
            // swiftlint:disable:next force_cast
            K.reduce(value: &typed) { next() as! K.Value }
            value = typed
        }
        same = { first, second in
            guard let first = first as? K.Value, let second = second as? K.Value else { return false }
            return PreferenceKeyBox.equal(first, second)
        }
    }

    /// Equality across an existential; a value that cannot say is always different.
    static func equal(_ a: Any, _ b: Any) -> Bool {
        guard let a = a as? any Equatable else {
            return sameReference(a, b) ?? false
        }
        func open<Value: Equatable>(_ a: Value) -> Bool {
            (b as? Value).map { $0 == a } ?? false
        }
        return open(a)
    }
}

/// One `.preference` or `.anchorPreference` write a node carries.
struct PreferenceSeed {
    /// Which key it feeds, and how.
    let box: PreferenceKeyBox

    /// The value this write offers - asked at fold, so a carried element's
    /// offer re-reads what its write stands for: a text's layout answers for
    /// the report the host last handed in, not the one its render saw.
    let value: () -> Any

    /// A seed offering `value` - the same answer every fold, which is every
    /// `.preference` write's.
    init(box: PreferenceKeyBox, value: Any) {
        self.box = box
        self.value = { value }
    }

    /// A seed whose offer is worked out as the fold asks it.
    init(box: PreferenceKeyBox, lazy value: @escaping () -> Any) {
        self.box = box
        self.value = value
    }
}

/// An `.onPreferenceChange` listener a node carries.
struct PreferenceObserver {
    /// Which key it hears, and how to compare.
    let box: PreferenceKeyBox

    /// What runs with the value it had and the one it now has.
    var run: ErasedChangeHandler
}

/// The observer as a rendered element keeps it.
struct PreferenceWatch {
    /// Which key it hears, and how to compare.
    let box: PreferenceKeyBox

    /// The answer it heard last - its default until the first fold lands.
    var last: Any

    /// What runs with the value it had and the one it now has.
    var run: ErasedChangeHandler
}

/// One `.transformPreference` rewrite a node carries.
struct PreferenceTransform {
    /// Which key it rewrites.
    let box: PreferenceKeyBox

    /// The rewrite, on `Any` carriers.
    let apply: (Any) -> Any
}

/// One key's folded answer, kept with the box that folded it.
struct FoldedPreference {
    /// How the value folds and compares.
    let box: PreferenceKeyBox

    /// What the subtree answers.
    var value: Any
}

extension Differ {
    /// 按树顺序合并偏好；首个值直接传递，后续同键值才归约，最后应用变换。
    func foldedPreferences(
        seeds: [PreferenceSeed],
        transforms: [PreferenceTransform],
        children: [RenderedNode]
    ) -> [ObjectIdentifier: FoldedPreference] {
        if seeds.isEmpty && transforms.isEmpty {
            if children.isEmpty { return [:] }
            if children.count == 1 { return children[0].preferenceValues }
            if children.count == 2 {
                if children[0].preferenceValues.isEmpty { return children[1].preferenceValues }
                if children[1].preferenceValues.isEmpty { return children[0].preferenceValues }
            }
        }
        var folded: [ObjectIdentifier: FoldedPreference] = [:]

        for seed in seeds {
            let value = seed.value()
            if var running = folded[seed.box.key] {
                seed.box.reduce(&running.value) { value }
                folded[seed.box.key] = running
            } else {
                folded[seed.box.key] = FoldedPreference(box: seed.box, value: value)
            }
        }

        for child in children {
            let childPrefs = child.preferenceValues
            guard !childPrefs.isEmpty else { continue }
            if folded.isEmpty {
                folded = childPrefs
            } else {
                for (key, answer) in childPrefs {
                    if var running = folded.removeValue(forKey: key) {
                        answer.box.reduce(&running.value) { answer.value }
                        folded[key] = running
                    } else {
                        folded[key] = answer
                    }
                }
            }
        }

        for transform in transforms {
            let answered = folded[transform.box.key]?.value ?? transform.box.makeDefault()
            folded[transform.box.key] = FoldedPreference(
                box: transform.box, value: transform.apply(answered))
        }

        return folded
    }
}
