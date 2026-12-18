import AppKit

/// Developer aid for the self-test: two-finger scroll events made inside this process, so the
/// gestures can be exercised from the menu bar item down to the list without a hand on the
/// trackpad. The events are only ever put into this app's own queue; nothing is posted to the
/// system, and nothing outside the self-test calls this.
enum SyntheticScroll {
    enum Step {
        /// Fingers resting, moving, lifting: `NSEvent.phase`.
        case mayBegin, began, changed, ended, cancelled
    }

    /// A trackpad scroll event that belongs to `window`.
    /// - dx, dy: what `scrollingDeltaX` / `scrollingDeltaY` report, in whole points. Positive
    ///   moves the content right / down.
    /// - location: in the window's coordinates (origin at the bottom left).
    @MainActor
    static func event(_ step: Step, dx: Int = 0, dy: Int = 0, in window: NSWindow, at location: NSPoint) -> NSEvent? {
        // A mouse-moved event carries the window and the point in it; its copy is retyped.
        guard let carrier = NSEvent.mouseEvent(
            with: .mouseMoved, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0),
            let copy = carrier.cgEvent?.copy() else { return nil }
        copy.type = .scrollWheel

        let phase: Int64
        switch step {
        case .began: phase = 1
        case .changed: phase = 2
        case .ended: phase = 4
        case .cancelled: phase = 8
        case .mayBegin: phase = 128
        }
        copy.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        copy.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
        copy.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
        copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(dy) / 10)
        copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(dx) / 10)
        copy.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        copy.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        // Not a named field: it feeds isDirectionInvertedFromDevice ("natural" scrolling, the
        // default). Should the number ever change, the events read as classic scrolling and
        // the self-test's swipe check says so.
        if let natural = CGEventField(rawValue: 137) {
            copy.setIntegerValueField(natural, value: 1)
        }
        return NSEvent(cgEvent: copy)
    }

    /// One whole gesture up to the point where the fingers are still down.
    @MainActor
    static func drag(dx: Int = 0, dy: Int = 0, steps: Int, in window: NSWindow, at location: NSPoint) -> [NSEvent] {
        var events = [event(.mayBegin, in: window, at: location), event(.began, dx: dx.signum() * 2, dy: dy.signum() * 2, in: window, at: location)]
        for _ in 0..<steps {
            events.append(event(.changed, dx: dx, dy: dy, in: window, at: location))
        }
        return events.compactMap { $0 }
    }

    /// The events on their way to the thread that posts them. They are made once and only
    /// read there, which the compiler cannot know about a class of AppKit's.
    private struct Batch: @unchecked Sendable {
        let events: [NSEvent]
    }

    /// Puts the events into this app's queue the way a trackpad would deliver them, a few
    /// milliseconds apart, and returns when the last one is in. They then pass the app's
    /// event monitors like real ones.
    static func post(_ events: [NSEvent], spacing: TimeInterval = 0.012) async {
        let batch = Batch(events: events)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInteractive).async {
                for event in batch.events {
                    NSApp.postEvent(event, atStart: false)
                    usleep(useconds_t(spacing * 1_000_000))
                }
                done.resume()
            }
        }
    }
}
