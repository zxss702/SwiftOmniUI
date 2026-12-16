//
//  SceneKeeper.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// What a host keeps of the application's scenes on a platform that restores no windows, the same on every such
/// host: at the start each scene it kept comes back with its values, and is offered the windows it had open; as the
/// scenes change they are kept again, including an empty snapshot after the last window closes. A later start
/// then connects one fresh scene instead of reopening windows the user already closed.
/// Design: docs/design/host/runtime.md#kept-scenes
@_spi(Host) @MainActor public final class SceneKeeper {
    /// Each standing scene's kept values, by the scene's key.
    private var values: [String: [String: HostValue]] = [:]

    /// The text kept last.
    private var kept: String?

    /// Nothing kept yet.
    public init() {}

    /// Connects kept scenes with their values and windows before the first render,
    /// so restoration is resolved before automatic launch chooses any additional window.
    public func restore(_ kept: KeptScenes, in runtime: HostRuntime) {
        let scenes = kept.scenes.isEmpty ? [KeptScenes.Scene()] : kept.scenes
        for scene in scenes {
            runtime.core.connectScene(
                restoring: scene.values, windows: scene.windows.map { (kind: $0.kind, value: $0.value) })
        }
        runtime.pump.turn()

        for (scene, element) in zip(scenes, KeptScenes.scenes(of: runtime.tree.root)) {
            values[KeptScenes.key(of: element)] = scene.values
        }
    }

    /// Keeps a scene's value as the act `persistSceneValue` carries it - the scene's key, the value's key, then the
    /// value; whether it was kept.
    @discardableResult
    public func keep(_ arguments: [HostValue]) -> Bool {
        guard arguments.count >= 3, let scene = arguments[0].name, let key = arguments[1].name else { return false }

        values[scene, default: [:]][key] = arguments[2]
        return true
    }

    /// The text to keep now that `root` holds its scenes as it does, where it differs from the text kept last; nil
    /// where it does not, or no tree is available. An available tree with no open windows writes empty text,
    /// replacing the previous snapshot before the native application exits.
    public func changed(root: MountedElement?) -> String? {
        guard let root else { return nil }
        let standing = Set(KeptScenes.scenes(of: root).map(KeptScenes.key(of:)))

        values = values.filter { standing.contains($0.key) }
        let text = KeptScenes(of: root, values: values).text
        guard text != kept else { return nil }
        kept = text
        return text
    }
}
