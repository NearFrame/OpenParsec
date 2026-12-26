import SwiftUI

// Called by the existing 2 Hz status poll. Keep transient limits out of UserDefaults.
struct StreamMonitor {
    private(set) var history: [Double] = []
    private(set) var summary = ""
    private var bad = 0
    private var good = 0
    private var cooldown = 0
    private var ceiling = 0

    mutating func sample(ms: Double, fps: Double, mbps: Double, queued: Int,
                         current: Int, limit: Int, adaptive: Bool) -> Int? {
        guard ms.isFinite, ms > 0, fps.isFinite, mbps.isFinite else {
            bad = 0
            good = 0
            return nil
        }
        summary = String(format: "%.0f FPS   %.0f ms   %.1f Mbps", fps, ms, mbps)
        history.append(ms)
        if history.count > 60 { history.removeFirst() }
        guard adaptive, limit >= 3, current > 0 else {
            ceiling = 0
            return nil
        }
        if ceiling != limit {
            ceiling = limit
            bad = 0
            good = 0
            cooldown = 0
        }
        if cooldown > 0 { cooldown -= 1; return nil }
        let baseline = history.min() ?? ms
        let congested = ms > max(55, baseline + 30) || queued >= 3
        bad = congested ? bad + 1 : 0
        good = !congested && ms < baseline + 12 && queued <= 1 ? good + 1 : 0
        let next: Int
        if current > limit { next = limit }
        else if bad >= 6 { next = max(3, current * 3 / 4) }
        else if good >= 24 { next = min(limit, current + max(1, limit / 10)) }
        else { return nil }
        good = 0
        bad = 0
        guard next != current else { return nil }
        cooldown = 10
        return next
    }
}

struct StreamStrip: View {
    let monitor: StreamMonitor
    var body: some View {
        HStack(spacing: 10) {
            Text(monitor.summary).font(.system(size: 11, weight: .semibold, design: .monospaced))
            Canvas { context, size in
                let scale = max(80, monitor.history.max() ?? 0)
                var line = Path()
                for (index, value) in monitor.history.enumerated() {
                    let x = Double(60 - monitor.history.count + index) / 59
                    let point = CGPoint(x: x * size.width, y: (1 - value / scale) * size.height)
                    if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                context.stroke(line, with: .color(.metricsAccent), lineWidth: 1.5)
            }
            .frame(width: 66, height: 16)
            .accessibilityLabel("Latencia de los últimos 30 segundos")
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(Color.black.opacity(0.88), in: Capsule())
        .allowsHitTesting(false)
    }
}

struct StreamOptions: View {
    @AppStorage("stream.compact") private var compact = false
    @AppStorage("stream.adaptive") private var adaptive = false
    @ObservedObject private var settings = SettingsStore.shared

    private func apply(_ fps: Int, _ mbps: Int) {
        settings.preferredFramesPerSecond = fps
        settings.bitrate = mbps
        settings.constantFps = false
    }

    var body: some View {
        VStack(spacing: 14) {
            Menu {
                Button("Calidad · 60 FPS / 30 Mbps") { apply(60, 30) }
                Button("Rendimiento · FPS máx. / 15 Mbps") { apply(0, 15) }
                Button("Ahorro · 30 FPS / 5 Mbps") { apply(30, 5) }
            } label: {
                Label("Aplicar preajuste de vídeo", systemImage: "slider.horizontal.3")
                    .foregroundColor(.metricsAccent).frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle("FPS, latencia y bitrate", isOn: $compact)
            Toggle("Bitrate adaptativo", isOn: $adaptive)
            if adaptive {
                Text("El bitrate elegido es el máximo. Con Host Default se usa el límite del PC.")
                    .font(.footnote)
            }
        }.padding(.horizontal)
    }
}

private extension Color {
    static let metricsAccent = Color(red: 0.82, green: 0.63, blue: 1)
}
