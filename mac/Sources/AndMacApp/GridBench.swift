import AppKit
import QuartzCore

/// Dev aid (ANDMAC_BENCH=1): measures time to first screen, then scrolls the folder by itself and counts
/// late frames and memory. Prints `BENCH` lines to stdout and quits.
@MainActor
final class GridBench: NSObject {
    private let model: AppModel
    private weak var scroll: NSScrollView?
    private var started = false
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var phase = 0
    private var phaseTime: CFTimeInterval = 0
    private var frames = 0, late = 0, veryLate = 0
    private var worst: CFTimeInterval = 0
    private var peak: Double = 0
    /// (name, points per second, seconds)
    private let phases: [(String, CGFloat, Double)] = [("steady", 1500, 15), ("fast", 9000, 14)]

    init(model: AppModel, scroll: NSScrollView) { self.model = model; self.scroll = scroll }

    func listingArrived() {
        guard !started else { return }
        started = true
        Task {
            for _ in 0 ..< 600 where model.firstScreenSeconds == nil || model.listSeconds == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
            print(String(format: "BENCH items=%d cellsMs=%.0f listMs=%.0f firstThumbMs=%.0f firstScreenMs=%.0f memMB=%.0f",
                         model.entries.count, (model.entriesSeconds ?? -1) * 1000, (model.listSeconds ?? -1) * 1000, (model.firstThumbSeconds ?? -1) * 1000,
                         (model.firstScreenSeconds ?? -1) * 1000, Self.memoryMB()))
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            link = scroll?.displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if last == 0 {
                print("BENCH no display frames (display asleep or screen locked): timing main-thread work per 60 Hz step instead")
                link?.invalidate()
                await runOffscreen()
            }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll, let doc = scroll.documentView else { return }
        defer { last = link.timestamp }
        guard last > 0 else { return }
        let dt = link.timestamp - last
        let nominal = link.targetTimestamp - link.timestamp
        frames += 1
        if dt > nominal * 1.5 { late += 1 }
        if dt > 0.05 { veryLate += 1 }
        worst = max(worst, dt)
        peak = max(peak, Self.memoryMB())
        let (name, speed, seconds) = phases[phase]
        phaseTime += dt
        let maxY = doc.frame.height - scroll.contentView.bounds.height
        let y = min(maxY, scroll.contentView.bounds.origin.y + speed * CGFloat(dt))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        if phaseTime >= seconds || y >= maxY {
            print(String(format: "BENCH %@ speed=%.0fpt/s secs=%.1f frames=%d late=%d over50ms=%d worstMs=%.0f refreshHz=%.0f reachedPt=%.0f/%.0f peakMemMB=%.0f",
                         name, speed, phaseTime, frames, late, veryLate, worst * 1000, 1 / nominal, y, maxY, peak))
            phase += 1; phaseTime = 0; frames = 0; late = 0; veryLate = 0; worst = 0
            if phase == phases.count { link.invalidate(); finish() }
        }
    }

    /// Fallback without a display: scroll in 60 Hz steps and time layout + drawing on the main thread.
    /// This is NOT a presented-frame measurement; a step over 16.7 ms would have dropped a frame.
    private func runOffscreen() async {
        guard let scroll, let doc = scroll.documentView else { return }
        for (name, speed, seconds) in phases {
            var costs: [Double] = []
            let maxY = doc.frame.height - scroll.contentView.bounds.height
            while Double(costs.count) < seconds * 60, scroll.contentView.bounds.origin.y < maxY {
                let t = CACurrentMediaTime()
                let y = min(maxY, scroll.contentView.bounds.origin.y + speed / 60)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
                scroll.layoutSubtreeIfNeeded()
                scroll.displayIfNeeded()
                CATransaction.flush()
                let cost = CACurrentMediaTime() - t
                costs.append(cost * 1000)
                peak = max(peak, Self.memoryMB())
                try? await Task.sleep(nanoseconds: UInt64(max(0.001, 1.0 / 60 - cost) * 1e9))
            }
            let sorted = costs.sorted()
            guard !sorted.isEmpty else { continue }
            print(String(format: "BENCH %@ speed=%.0fpt/s steps=%d p50Ms=%.1f p95Ms=%.1f maxMs=%.1f over16ms=%d reachedPt=%.0f/%.0f peakMemMB=%.0f",
                         name, speed, sorted.count, sorted[sorted.count / 2], sorted[sorted.count * 95 / 100], sorted.last!,
                         sorted.filter { $0 > 16.7 }.count, scroll.contentView.bounds.origin.y, maxY, peak))
        }
        finish()
    }

    private func finish() {
        Task {
            // How long until the cells where the scroll stopped are filled in.
            let t = Date()
            while !model.viewportFilled && Date().timeIntervalSince(t) < 30 { try? await Task.sleep(nanoseconds: 50_000_000) }
            print(String(format: "BENCH settled filledMs=%.0f memMB=%.0f peakImageMB=%.0f %@", Date().timeIntervalSince(t) * 1000,
                         Self.memoryMB(), Double(model.peakImageBytes) / 1_048_576, await model.loaderSummary()))
            // Dev aid: ANDMAC_BENCH_VMMAP=<file> saves where the memory is.
            if let out = ProcessInfo.processInfo.environment["ANDMAC_BENCH_VMMAP"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = ["-c", "/usr/bin/vmmap --summary \(getpid()) > \"$0\" 2>&1", out]
                try? p.run(); p.waitUntilExit()
            }
            exit(0)
        }
    }

    /// Physical footprint, as shown by Activity Monitor.
    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}
