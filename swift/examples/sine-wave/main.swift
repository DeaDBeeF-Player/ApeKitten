// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// The Swift version of examples/sine-wave: a view which draws, two sliders, a delegate. It is written for macOS and
// builds there with `swiftc main.swift`; on Linux it builds against ApeKitten (see swift/README.md).
import AppKit

final class SineWaveView: NSView {
    var amplitude = 50.0
    var frequency = 100.0

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 100)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds

        NSColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1).setFill()
        NSBezierPath.fill(bounds)

        let width = bounds.size.width
        let height = bounds.size.height
        let midY = height * 0.5

        let axis = NSBezierPath()
        axis.lineWidth = 1
        axis.move(to: NSPoint(x: 0, y: midY))
        axis.line(to: NSPoint(x: width, y: midY))
        NSColor(red: 0.25, green: 0.28, blue: 0.34, alpha: 1).setStroke()
        axis.stroke()

        if width > 1 && height > 1 {
            let amplitudePx = amplitude / 100 * (height * 0.5 - 6)
            let cycles = frequency / 20

            let wave = NSBezierPath()
            wave.lineWidth = 2
            for i in 0...Int(width) {
                let x = Double(i)
                let phase = x / width * cycles * 2 * Double.pi
                let point = NSPoint(x: x, y: midY + amplitudePx * sin(phase))
                if i == 0 {
                    wave.move(to: point)
                } else {
                    wave.line(to: point)
                }
            }
            NSColor(red: 0.25, green: 0.78, blue: 1, alpha: 1).setStroke()
            wave.stroke()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var amplitudeSlider: NSSlider!
    var frequencySlider: NSSlider!
    var sineWaveView: SineWaveView!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let frame = NSRect(x: 0, y: 0, width: 480, height: 200)
        window = NSWindow(contentRect: frame,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered,
                          defer: false)
        window.title = "Sine Wave (Swift)"

        amplitudeSlider = NSSlider(frame: .zero)
        amplitudeSlider.minValue = 0
        amplitudeSlider.maxValue = 100
        amplitudeSlider.doubleValue = 50
        amplitudeSlider.isContinuous = true
        amplitudeSlider.target = self
        amplitudeSlider.action = #selector(amplitudeChanged(_:))

        frequencySlider = NSSlider(frame: .zero)
        frequencySlider.minValue = 10
        frequencySlider.maxValue = 1000
        frequencySlider.doubleValue = 100
        frequencySlider.isContinuous = true
        frequencySlider.target = self
        frequencySlider.action = #selector(frequencyChanged(_:))

        sineWaveView = SineWaveView(frame: NSRect(x: 0, y: 0, width: 448, height: 100))
        sineWaveView.amplitude = amplitudeSlider.doubleValue
        sineWaveView.frequency = frequencySlider.doubleValue
        sineWaveView.translatesAutoresizingMaskIntoConstraints = false
        sineWaveView.heightAnchor.constraint(equalToConstant: 100).isActive = true

        let stackView = NSStackView(frame: frame)
        stackView.orientation = .vertical
        stackView.spacing = 12
        stackView.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stackView.addArrangedSubview(amplitudeSlider)
        stackView.addArrangedSubview(frequencySlider)
        stackView.addArrangedSubview(sineWaveView)

        window.contentView = stackView
        window.center()
        window.makeKeyAndOrderFront(nil)

        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func amplitudeChanged(_ sender: NSSlider) {
        sineWaveView.amplitude = sender.doubleValue
        sineWaveView.needsDisplay = true
    }

    @objc func frequencyChanged(_ sender: NSSlider) {
        sineWaveView.frequency = sender.doubleValue
        sineWaveView.needsDisplay = true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
