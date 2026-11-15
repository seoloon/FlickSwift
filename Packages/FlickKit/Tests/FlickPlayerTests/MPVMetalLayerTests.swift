import Foundation
import QuartzCore
import Testing
@testable import FlickPlayer

// The spike's `MPVMetalLayer` fixes (Task 1; review follow-up).

/// Blocks the calling thread (synchronous on purpose: the test holds main).
private func wait(_ semaphore: DispatchSemaphore, ms: Int) -> DispatchTimeoutResult {
    semaphore.wait(timeout: .now() + .milliseconds(ms))
}

@Suite struct MPVMetalLayerTests {
    /// MoltenVK sets 1×1 to force a presentation; such sizes never stick.
    @Test @MainActor func tinyDrawableSizesAreIgnored() {
        let layer = MPVMetalLayer()
        layer.drawableSize = CGSize(width: 640, height: 360)
        layer.drawableSize = CGSize(width: 1, height: 1)
        #expect(layer.drawableSize == CGSize(width: 640, height: 360))
        layer.drawableSize = .zero
        #expect(layer.drawableSize == CGSize(width: 640, height: 360))
    }

    /// A setter called from mpv's thread runs on the main thread: it cannot
    /// complete while main is busy, and does once main is free again.
    @Test @MainActor func backgroundSettersAreAppliedOnMain() async {
        let layer = MPVMetalLayer()
        layer.drawableSize = CGSize(width: 640, height: 360)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            layer.drawableSize = CGSize(width: 320, height: 240)
            layer.isOpaque = false
            done.signal()
        }
        // Main is held here: the setter waits for it.
        #expect(wait(done, ms: 300) == .timedOut)
        #expect(layer.drawableSize == CGSize(width: 640, height: 360))
        // Main is free while this task sleeps: the setter completes.
        var completed = false
        for _ in 0..<200 where !completed {
            try? await Task.sleep(for: .milliseconds(10))
            completed = wait(done, ms: 0) == .success
        }
        #expect(completed)
        #expect(layer.drawableSize == CGSize(width: 320, height: 240))
        #expect(layer.isOpaque == false)
    }
}
