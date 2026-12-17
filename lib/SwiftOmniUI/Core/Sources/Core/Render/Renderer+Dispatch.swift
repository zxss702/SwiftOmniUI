//
//  Renderer+Dispatch.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/11/30.
//

// What an id the host reports runs: a handler, or a continuation waiting.
// Design: docs/design/core/render.md#starting-a-handler

extension Renderer {
    /// Runs what an id refers to: an element's handler, or a waiting continuation
    /// when negative. False for an unknown id, which is not an error.
    func dispatch(_ handlerId: Int) -> Bool {
        if handlerId < 0 {
            // Removed under the lock, invoked outside it: a resume may run code that takes it.
            let taken = guarded.withLock { completions.removeValue(forKey: handlerId) }

            guard let completion = taken else { return false }
            completion(ReplyBuffer.current)

            // Nothing runs here: the job a resume produces does not exist yet.
            return true
        }

        // The differ holds these: a carried element still answers for its buttons.
        if let sync = differ.syncHandler(handlerId) {
            let previousDiffer = DispatchContext.differ
            let previousEnv = DispatchContext.envValues
            DispatchContext.differ = differ
            DispatchContext.envValues = differ.handlerEnvironments[handlerId]
            defer {
                DispatchContext.differ = previousDiffer
                DispatchContext.envValues = previousEnv
            }
            sync()
            return true
        }

        guard let handler = differ.handler(handlerId) else { return false }

        start(handler)
        return true
    }

    /// The code objects the element of `id` lent its host - a `CustomLayout`'s
    /// layout box, a child's `.layoutValue` tags.
    func codeObjects(for id: ElementId) -> NodeCode? {
        differ.codeObjects(for: id)
    }

    /// Runs a size-dependent Canvas renderer at its actual native allocation.
    /// A nil answer means this is an ordinary property-drawn Canvas. The
    /// drawing remains in the rendered baseline for the next diff even though
    /// the host received it directly during layout.
    @MainActor func canvasDrawing(for id: ElementId, size: Size) -> [DrawCommand]? {
        differ.canvasDrawing(for: id, size: size)
    }

    @MainActor func shapePath(for id: ElementId, size: Size) -> [Double]? {
        differ.shapePath(for: id, size: size)
    }

    /// Starts a dispatched event's handler - the road a test exercises too.
    func start(_ handler: @escaping EventHandler) {
        // Read now: a handler that suspends keeps the payload it started with.
        begin(handler, payload: EventBuffer.current)
    }

    /// Runs a handler a render's walk found, with no payload.
    func run(_ handler: @escaping EventHandler) {
        begin(handler, payload: nil)
    }

    private func begin(_ handler: @escaping EventHandler, payload: [PropValue]?) {
        let carried = CarriedHandler(run: handler)

        let run: @Sendable @MainActor () async -> Void = {
            if let payload {
                EventBuffer.current = payload
            }

            do {
                try await carried.run()
            } catch {
                Renderer.shared.report(error)
            }
        }

        Task(operation: run)

        stateUIRunJobs()
    }

    /// Starts a handler on `MainActor` in a later turn - for what a render found
    /// with no settle pass left.
    func queue(_ handler: @escaping EventHandler) {
        let carried = CarriedHandler(run: handler)

        Task { @MainActor in
            do {
                try await carried.run()
            } catch {
                Renderer.shared.report(error)
            }
        }
    }
}

/// Carries a handler into its `MainActor` task, the one place its sendability
/// is promised.
/// Design: docs/design/core/render.md#the-event-and-reply-buffers
private struct CarriedHandler: @unchecked Sendable {
    let run: EventHandler
}

/// The payload of the event being dispatched, in the event's declared order.
/// Design: docs/design/core/render.md#the-event-and-reply-buffers
enum EventBuffer {
    // Written and read during one dispatch, on the UI thread.
    nonisolated(unsafe) static var current: [PropValue] = []
    nonisolated(unsafe) static var textLayout: TextLayoutReport?

    /// A tap has no declared payload. Its recognizer additionally carries
    /// an internal run index through the legacy event buffer so composed
    /// single/double-tap modifiers can choose the matching action.
    static var tapRun: Int? {
        guard current.count == 1, case .number(let value) = current[0],
              let run = Int(exactly: value), run >= 0 else { return nil }
        return run
    }

    static func voidPayload(for event: Event) -> [PropValue] {
        event == .tapGesture && tapRun != nil ? [] : current
    }
}

/// The differ whose handler is running.
enum DispatchContext {
    nonisolated(unsafe) static var differ: Differ?

    /// The keyed environment the running handler was registered under - a
    /// view it stores for later mounting carries it.
    nonisolated(unsafe) static var envValues: EnvironmentValues?
}

/// The outcome of the act being answered, read by the continuation it resumes.
enum ReplyBuffer {
    // Written and read during one dispatch, on the UI thread.
    nonisolated(unsafe) static var current: Reply = .finished([])
}
