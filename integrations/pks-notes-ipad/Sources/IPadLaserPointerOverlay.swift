import SwiftUI

struct IPadLaserTrailPoint: Equatable {
    let point: CGPoint
    let timestamp: TimeInterval
}

@MainActor
final class IPadLaserPointerController: ObservableObject {
    nonisolated static let defaultFadeDuration: TimeInterval = 0.85
    nonisolated static let maxPoints = 180

    @Published private(set) var trail: [IPadLaserTrailPoint] = []
    @Published private(set) var activePoint: CGPoint?

    let fadeDuration: TimeInterval
    private var cleanupWorkItem: DispatchWorkItem?

    init(fadeDuration: TimeInterval = defaultFadeDuration) {
        self.fadeDuration = max(0.2, fadeDuration)
    }

    func begin(at point: CGPoint, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        cleanupWorkItem?.cancel()
        cleanupWorkItem = nil
        activePoint = point
        append(point, now: now)
    }

    func move(to point: CGPoint, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        activePoint = point
        append(point, now: now)
    }

    func end(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        activePoint = nil
        pruneExpired(now: now)
        scheduleCleanupIfNeeded()
    }

    func clear() {
        cleanupWorkItem?.cancel()
        cleanupWorkItem = nil
        activePoint = nil
        if !trail.isEmpty {
            trail.removeAll(keepingCapacity: false)
        }
    }

    private func scheduleCleanupIfNeeded() {
        cleanupWorkItem?.cancel()
        guard activePoint == nil, !trail.isEmpty else {
            cleanupWorkItem = nil
            return
        }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pruneExpired()
                if self.activePoint == nil && !self.trail.isEmpty {
                    self.scheduleCleanupIfNeeded()
                }
            }
        }
        cleanupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeDuration + 0.05, execute: work)
    }

    func pruneExpired(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let cutoff = now - fadeDuration
        guard let firstValid = trail.firstIndex(where: { $0.timestamp >= cutoff }) else {
            if !trail.isEmpty {
                trail.removeAll(keepingCapacity: true)
            }
            return
        }
        if firstValid > 0 {
            trail.removeFirst(firstValid)
        }
    }

    private func append(_ point: CGPoint, now: TimeInterval) {
        if let last = trail.last {
            let dist = hypot(point.x - last.point.x, point.y - last.point.y)
            if dist < 1.5 && now - last.timestamp < 0.016 {
                return
            }
        }
        trail.append(IPadLaserTrailPoint(point: point, timestamp: now))
        pruneExpired(now: now)
        if trail.count > Self.maxPoints {
            trail.removeFirst(trail.count - Self.maxPoints)
        }
    }
}

/// Non-persistent presentation laser pointer overlay that leaves the PencilKit drawing
/// and undo history completely untouched.
struct IPadLaserPointerOverlay: View {
    @ObservedObject var controller: IPadLaserPointerController
    let isActive: Bool
    var color: Color = Color(red: 1.0, green: 0.24, blue: 0.22)

    var body: some View {
        ZStack {
            if !controller.trail.isEmpty || controller.activePoint != nil {
                TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    Canvas { context, _ in
                        let cutoff = now - controller.fadeDuration
                        let visible = controller.trail.filter { $0.timestamp >= cutoff }
                        if visible.count >= 2 {
                            for idx in 1..<visible.count {
                                let prev = visible[idx - 1]
                                let curr = visible[idx]
                                let age = now - curr.timestamp
                                let fraction = max(0, min(1, 1.0 - (age / controller.fadeDuration)))
                                var segment = Path()
                                segment.move(to: prev.point)
                                segment.addLine(to: curr.point)
                                // Outer glow halo
                                context.stroke(
                                    segment,
                                    with: .color(color.opacity(fraction * 0.32)),
                                    style: StrokeStyle(lineWidth: 10.0 * (0.4 + 0.6 * fraction), lineCap: .round, lineJoin: .round)
                                )
                                // Bright inner laser core
                                context.stroke(
                                    segment,
                                    with: .color(color.opacity(fraction * 0.92)),
                                    style: StrokeStyle(lineWidth: 3.2 * (0.4 + 0.6 * fraction), lineCap: .round, lineJoin: .round)
                                )
                            }
                        }
                        if let tip = controller.activePoint {
                            let haloRect = CGRect(x: tip.x - 11, y: tip.y - 11, width: 22, height: 22)
                            let coreRect = CGRect(x: tip.x - 4.5, y: tip.y - 4.5, width: 9, height: 9)
                            context.fill(Path(ellipseIn: haloRect), with: .color(color.opacity(0.32)))
                            context.fill(Path(ellipseIn: coreRect), with: .color(.white.opacity(0.95)))
                            context.stroke(
                                Path(ellipseIn: coreRect),
                                with: .color(color),
                                lineWidth: 2
                            )
                        }
                    }
                    .allowsHitTesting(false)
                }
            }

            if isActive {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if controller.activePoint == nil {
                                    controller.begin(at: value.location)
                                } else {
                                    controller.move(to: value.location)
                                }
                            }
                            .onEnded { _ in
                                controller.end()
                            }
                    )
                    .accessibilityLabel(String(localized: "Laser Pointer Canvas"))
                    .accessibilityIdentifier("leafspan.handwritten.laserCanvas")
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                controller.clear()
            }
        }
        .allowsHitTesting(isActive)
    }
}
