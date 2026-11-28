import Foundation

@MainActor
protocol CapturePauseScheduledTask: AnyObject {
    func cancel()
}

@MainActor
protocol CapturePauseScheduling: AnyObject {
    func schedule(
        after interval: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> CapturePauseScheduledTask
}

@MainActor
final class RunLoopCapturePauseScheduler: CapturePauseScheduling {
    func schedule(
        after interval: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> CapturePauseScheduledTask {
        let timer = Timer.scheduledTimer(withTimeInterval: max(0, interval), repeats: false) { _ in
            Task { @MainActor in action() }
        }
        return RunLoopCapturePauseTask(timer: timer)
    }
}

@MainActor
private final class RunLoopCapturePauseTask: CapturePauseScheduledTask {
    private var timer: Timer?

    init(timer: Timer) {
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }
}

@MainActor
final class CapturePauseCoordinator {
    private let settings: ClipboardSettings
    private let now: () -> Date
    private let scheduler: CapturePauseScheduling
    private let setMonitoring: (Bool) -> Void
    private var scheduledTask: CapturePauseScheduledTask?

    init(
        settings: ClipboardSettings,
        now: @escaping () -> Date = { .now },
        scheduler: CapturePauseScheduling = RunLoopCapturePauseScheduler(),
        setMonitoring: @escaping (Bool) -> Void
    ) {
        self.settings = settings
        self.now = now
        self.scheduler = scheduler
        self.setMonitoring = setMonitoring
    }

    func pause(for duration: TimeInterval, now overrideNow: Date? = nil) {
        guard settings.isCaptureEnabled else { return }
        settings.capturePausedUntil = (overrideNow ?? now()).addingTimeInterval(max(0, duration))
        reconcile(now: overrideNow)
    }

    func resumeNow(now overrideNow: Date? = nil) {
        settings.capturePausedUntil = nil
        reconcile(now: overrideNow)
    }

    func reconcile(now overrideNow: Date? = nil) {
        scheduledTask?.cancel()
        scheduledTask = nil
        let currentTime = overrideNow ?? now()

        guard settings.isCaptureEnabled else {
            settings.capturePausedUntil = nil
            setMonitoring(false)
            return
        }

        if let pauseEnd = settings.capturePausedUntil {
            if pauseEnd > currentTime {
                setMonitoring(false)
                scheduledTask = scheduler.schedule(after: pauseEnd.timeIntervalSince(currentTime)) { [weak self] in
                    self?.reconcile()
                }
                return
            }
            settings.capturePausedUntil = nil
        }
        setMonitoring(true)
    }
}
