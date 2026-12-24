// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// ApeKitten's AppKit calling back into Swift classes (needs RUNTIME=apple and a display, see swift/README.md): the
// target and action of a button, the application delegate, a table's data source, a timer and a view's drawRect:.
import AppKit
import ObjectiveC

var log: [String] = []

// a view which draws itself
final class Canvas: NSView {
    var drawn = ""

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.setStroke()
        NSColor.red.setFill()
        NSBezierPath(rect: NSRect(x: 10, y: 10, width: 20, height: 20)).fill()
        let transform = NSAffineTransform()
        transform.translateX(by: 5, yBy: 5)
        transform.concat()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 4, height: 4)).fill()
        let context = NSGraphicsContext.current != nil
        drawn = "\(dirtyRect.size.width)x\(dirtyRect.size.height) flipped \(isFlipped) context \(context)"
    }
}

final class Controller: NSObject, NSApplicationDelegate {
    var clicks = 0
    let canvas = Canvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))

    @objc func clicked(_ sender: NSButton) {
        clicks += 1
        log.append("clicked \(clicks) by \(String(cString: sender.title.utf8String!))")
    }

    // called by -[NSApplication run]
    func applicationDidFinishLaunching(_ notification: NSNotification) {
        log.append("did finish launching")
        print(log.joined(separator: ", "))
        print("clicks:", clicks)

        let window = NSWindow(contentRect: canvas.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = canvas
        // with a column the table asks for the values it shows
        let column = NSTableColumn()
        column.width = 100
        table.addTableColumn(column)
        table.frame = NSRect(x: 0, y: 100, width: 320, height: 100)
        canvas.addSubview(table)
        window.makeKeyAndOrderFront(nil)
        // wait for the first drawRect: and the values
        _ = Timer.scheduledTimer(timeInterval: 0.05, target: self, selector: #selector(Controller.tick(_:)),
                                 userInfo: nil, repeats: true)
    }

    var ticks = 0

    @objc func tick(_ timer: Timer) {
        ticks += 1
        if (canvas.drawn.isEmpty || source.rows.count < 3) && ticks < 200 {
            return
        }
        print("drawn:", canvas.drawn)
        print("values for the rows:", source.rows.sorted(), "of a column:", source.columns)
        NSApplication.shared.terminate(nil)   // ends the process
    }
}

// a data source: the table asks for the number of rows and for the value of a cell (`id`, which the Swift method
// returns as `Any?`)
final class Source: NSObject, NSTableViewDataSource {
    var asked = 0
    var values = 0
    var rows = Set<Int>()   // which rows it was asked for (how often is up to the table)
    var columns = true      // always with the column

    func numberOfRows(in tableView: NSTableView) -> Int {
        asked += 1
        return 3
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        values += 1
        rows.insert(row)
        columns = columns && tableColumn != nil
        return "row".withCString { NSString(utf8String: $0)! }
    }
}

let app = NSApplication.shared
let source = Source()
let table = NSTableView()
table.dataSource = source
table.reloadData()
log.append("table has \(table.numberOfRows) rows, asked \(source.asked) times for the count and \(source.values) times for a value")
let controller = Controller()
app.delegate = controller

let title = "Click".withCString { NSString(utf8String: $0)! }
let button = NSButton(title: title, target: controller, action: #selector(Controller.clicked(_:)))
button.performClick(nil)
button.performClick(nil)

app.run()
