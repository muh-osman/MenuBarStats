import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let sampler = SystemSampler()
    private var timer: Timer?
    private let cpuItem = NSMenuItem(title: "--", action: nil, keyEquivalent: "")
    private let gpuItem = NSMenuItem(title: "--", action: nil, keyEquivalent: "")
    private let memoryItem = NSMenuItem(title: "--", action: nil, keyEquivalent: "")
    private let networkItem = NSMenuItem(title: "--", action: nil, keyEquivalent: "")
    private let cpuSymbol = AppDelegate.symbol(systemName: "cpu", label: "CPU")
    private let gpuSymbol = AppDelegate.gpuSymbol(label: "GPU")
    private let memorySymbol = AppDelegate.symbol(systemName: "memorychip", label: "Memory")
    private let networkSymbol = AppDelegate.symbol(systemName: "network", label: "Network")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        let menu = NSMenu()
        menu.delegate = self
        cpuItem.image = cpuSymbol
        gpuItem.image = gpuSymbol
        memoryItem.image = memorySymbol
        networkItem.image = networkSymbol
        cpuItem.isEnabled = false
        gpuItem.isEnabled = false
        memoryItem.isEnabled = false
        networkItem.isEnabled = false
        menu.addItem(cpuItem)
        menu.addItem(gpuItem)
        menu.addItem(memoryItem)
        menu.addItem(networkItem)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu

        item.button?.imagePosition = .imageOnly
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func refresh() {
        let sample = sampler.sample()
        let cpuText = sample.cpuPercent.map { "\(Self.percent($0))%" } ?? "--%"
        let gpuText = sample.gpuPercent.map { "\(Self.percent($0))%" } ?? "--%"
        let cpuTemp = Self.temperature(sample.cpuTemperature)
        let gpuTemp = Self.temperature(sample.gpuTemperature)
        let ramTemp = Self.temperature(sample.ramTemperature)

        let ramText: String
        if let used = sample.memoryUsedBytes, sample.memoryTotalBytes > 0 {
            let ratio = min(max(Double(used) / Double(sample.memoryTotalBytes), 0), 1)
            let ramPercent = Self.percent(ratio * 100)
            ramText = "\(ramPercent)%"
            memoryItem.title = "\(Self.gigabytes(used)) GB of \(Self.gigabytes(sample.memoryTotalBytes)) GB (\(ramPercent)%)   \(ramTemp)"
        } else {
            ramText = "--%"
            memoryItem.title = ramTemp
        }

        let downloadText = "↓\(Self.rate(sample.downloadBytesPerSecond))"
        let uploadText = "↑\(Self.rate(sample.uploadBytesPerSecond))"
        networkItem.title = "↑ \(Self.rateDetail(sample.uploadBytesPerSecond))   ↓ \(Self.rateDetail(sample.downloadBytesPerSecond))"

        cpuItem.title = "\(cpuText)   \(cpuTemp)"
        gpuItem.title = "\(gpuText)   \(gpuTemp)"
        guard let button = statusItem?.button else { return }
        button.image = Self.statusImage(
            cpu: (cpuSymbol, cpuText, cpuTemp),
            gpu: (gpuSymbol, gpuText, gpuTemp),
            memory: (memorySymbol, ramText, ramTemp),
            network: (networkSymbol, uploadText, downloadText)
        )
        button.image?.isTemplate = true
        button.title = ""
        button.toolTip = "CPU \(cpuText) \(cpuTemp)   GPU \(gpuText) \(gpuTemp)   Memory \(ramText) \(ramTemp)   Network \(uploadText) \(downloadText)"
    }

    private static func statusImage(
        cpu: (NSImage, String, String),
        gpu: (NSImage, String, String),
        memory: (NSImage, String, String),
        network: (NSImage, String, String)
    ) -> NSImage {
        let height = NSStatusBar.system.thickness
        let topFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        let tempFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        let topAttributes: [NSAttributedString.Key: Any] = [
            .font: topFont,
            .foregroundColor: NSColor.black
        ]
        let tempAttributes: [NSAttributedString.Key: Any] = [
            .font: tempFont,
            .foregroundColor: NSColor.black
        ]

        let percentColumn = reservedWidth(
            samples: ["100%", "88%", cpu.1, gpu.1, memory.1],
            attributes: topAttributes
        )
        let tempColumn = reservedWidth(
            samples: ["100°", "88°", cpu.2, gpu.2, memory.2],
            attributes: tempAttributes
        )
        let rateColumn = reservedWidth(
            samples: ["↓0.0K", "↓999K", "↓9.9M", "↓999M", "↑0.0K", "↑999K", "↑9.9M", "↑999M", network.1, network.2],
            attributes: topAttributes
        )
        let cpuColumn = max(percentColumn, tempColumn)
        let gpuColumn = cpuColumn
        let memoryColumn = cpuColumn
        let networkColumn = rateColumn
        let iconSide = min(cpu.0.size.width, 13)
        let gap: CGFloat = 4
        let groupGap: CGFloat = 10
        let width = ceil(
            iconSide + gap + cpuColumn
                + groupGap
                + iconSide + gap + gpuColumn
                + groupGap
                + iconSide + gap + memoryColumn
                + groupGap
                + iconSide + gap + networkColumn
        )

        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            var x: CGFloat = 0
            x = drawMetric(
                icon: cpu.0,
                percent: cpu.1,
                temperature: cpu.2,
                x: x,
                height: height,
                iconSide: iconSide,
                columnWidth: cpuColumn,
                gap: gap,
                topAttributes: topAttributes,
                tempAttributes: tempAttributes
            )
            x += groupGap
            x = drawMetric(
                icon: gpu.0,
                percent: gpu.1,
                temperature: gpu.2,
                x: x,
                height: height,
                iconSide: iconSide,
                columnWidth: gpuColumn,
                gap: gap,
                topAttributes: topAttributes,
                tempAttributes: tempAttributes
            )
            x += groupGap
            x = drawMetric(
                icon: memory.0,
                percent: memory.1,
                temperature: memory.2,
                x: x,
                height: height,
                iconSide: iconSide,
                columnWidth: memoryColumn,
                gap: gap,
                topAttributes: topAttributes,
                tempAttributes: tempAttributes
            )
            x += groupGap
            drawMetric(
                icon: network.0,
                percent: network.1,
                temperature: network.2,
                x: x,
                height: height,
                iconSide: iconSide,
                columnWidth: networkColumn,
                gap: gap,
                topAttributes: topAttributes,
                tempAttributes: tempAttributes
            )
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func reservedWidth(
        samples: [String],
        attributes: [NSAttributedString.Key: Any]
    ) -> CGFloat {
        let widest = samples.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 22
        return ceil(max(widest, 22))
    }

    @discardableResult
    private static func drawMetric(
        icon: NSImage,
        percent: String,
        temperature: String,
        x: CGFloat,
        height: CGFloat,
        iconSide: CGFloat,
        columnWidth: CGFloat,
        gap: CGFloat,
        topAttributes: [NSAttributedString.Key: Any],
        tempAttributes: [NSAttributedString.Key: Any]
    ) -> CGFloat {
        let iconY = (height - iconSide) / 2
        drawIcon(icon, in: NSRect(x: x, y: iconY, width: iconSide, height: iconSide))

        let textX = x + iconSide + gap
        let percentSize = (percent as NSString).size(withAttributes: topAttributes)
        let tempSize = (temperature as NSString).size(withAttributes: tempAttributes)
        let percentX = textX + (columnWidth - percentSize.width) / 2
        let tempX = textX + (columnWidth - tempSize.width) / 2

        let lineY = floor(height / 2)
        let percentY = max(0, lineY - percentSize.height)
        let tempY = min(lineY + 1, height - tempSize.height)

        (percent as NSString).draw(at: NSPoint(x: percentX, y: percentY), withAttributes: topAttributes)

        NSColor.black.setStroke()
        let line = NSBezierPath()
        line.lineWidth = 1
        line.move(to: NSPoint(x: textX, y: lineY))
        line.line(to: NSPoint(x: textX + columnWidth, y: lineY))
        line.stroke()

        (temperature as NSString).draw(at: NSPoint(x: tempX, y: tempY), withAttributes: tempAttributes)
        return textX + columnWidth
    }

    private static func drawIcon(_ image: NSImage, in rect: NSRect) {
        let tinted = NSImage(size: rect.size, flipped: false) { bounds in
            image.draw(in: bounds)
            NSColor.black.setFill()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect)
    }

    private static func symbol(systemName: String, label: String) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.systemFontSize, weight: .medium)
        let image = NSImage(systemSymbolName: systemName, accessibilityDescription: label)?
            .withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }

    private static func gpuSymbol(label: String) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let line: CGFloat = 1.45
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let body = NSRect(x: 3.15, y: 3.15, width: 9.7, height: 9.7)
            let chip = NSBezierPath(
                roundedRect: body.insetBy(dx: line / 2, dy: line / 2),
                xRadius: 1.7,
                yRadius: 1.7
            )
            chip.lineWidth = line
            chip.lineJoinStyle = .round
            chip.stroke()

            let pinLength: CGFloat = 1.85
            let pinThickness: CGFloat = 1.45
            for index in 0..<3 {
                let t = CGFloat(index + 1) / 4
                let cx = body.minX + body.width * t
                let cy = body.minY + body.height * t
                NSBezierPath(
                    roundedRect: NSRect(x: cx - pinThickness / 2, y: body.maxY - 0.15, width: pinThickness, height: pinLength),
                    xRadius: pinThickness / 2,
                    yRadius: pinThickness / 2
                ).fill()
                NSBezierPath(
                    roundedRect: NSRect(x: cx - pinThickness / 2, y: body.minY - pinLength + 0.15, width: pinThickness, height: pinLength),
                    xRadius: pinThickness / 2,
                    yRadius: pinThickness / 2
                ).fill()
                NSBezierPath(
                    roundedRect: NSRect(x: body.minX - pinLength + 0.15, y: cy - pinThickness / 2, width: pinLength, height: pinThickness),
                    xRadius: pinThickness / 2,
                    yRadius: pinThickness / 2
                ).fill()
                NSBezierPath(
                    roundedRect: NSRect(x: body.maxX - 0.15, y: cy - pinThickness / 2, width: pinLength, height: pinThickness),
                    xRadius: pinThickness / 2,
                    yRadius: pinThickness / 2
                ).fill()
            }

            let triangle = NSBezierPath()
            triangle.lineWidth = 1.25
            triangle.lineJoinStyle = .round
            triangle.lineCapStyle = .round
            let width: CGFloat = 3.5
            let height: CGFloat = 3.8
            triangle.move(to: NSPoint(x: rect.midX - width * 0.38, y: rect.midY - height / 2))
            triangle.line(to: NSPoint(x: rect.midX - width * 0.38, y: rect.midY + height / 2))
            triangle.line(to: NSPoint(x: rect.midX + width * 0.62, y: rect.midY))
            triangle.close()
            triangle.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%02d", Int(min(max(value, 0), 100).rounded()))
    }

    private static func temperature(_ value: Double?) -> String {
        guard let value else { return "--°" }
        return "\(Int(value.rounded()))°"
    }

    private static func gigabytes(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        return String(format: "%.1f", gigabytes)
    }

    private static func rate(_ value: Double?) -> String {
        guard let value else { return "--" }
        let bytes = max(value, 0)
        let kilobytes = bytes / 1024
        if kilobytes < 10 { return String(format: "%.1fK", kilobytes) }
        if kilobytes < 1024 { return String(format: "%.0fK", kilobytes) }
        let megabytes = kilobytes / 1024
        if megabytes < 10 { return String(format: "%.1fM", megabytes) }
        if megabytes < 1024 { return String(format: "%.0fM", megabytes) }
        return String(format: "%.1fG", megabytes / 1024)
    }

    private static func rateDetail(_ value: Double?) -> String {
        guard let value else { return "--" }
        let bytes = max(value, 0)
        if bytes < 1024 { return String(format: "%.0f B/s", bytes) }
        let kilobytes = bytes / 1024
        if kilobytes < 1024 { return String(format: "%.1f KB/s", kilobytes) }
        let megabytes = kilobytes / 1024
        if megabytes < 1024 { return String(format: "%.2f MB/s", megabytes) }
        return String(format: "%.2f GB/s", megabytes / 1024)
    }
}
