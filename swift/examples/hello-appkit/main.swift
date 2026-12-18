// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// ApeKitten's AppKit calling back into Swift classes (needs RUNTIME=apple and a display, see swift/README.md): the
// target and action of a button, the application delegate.
import AppKit
import ObjectiveC

var log: [String] = []

final class Controller: NSObject, NSApplicationDelegate {
    var clicks = 0

    @objc func clicked(_ sender: NSButton) {
        clicks += 1
        log.append("clicked \(clicks) by \(String(cString: sender.title.utf8String))")
    }

    // called by -[NSApplication run]
    func applicationDidFinishLaunching(_ notification: NSNotification) {
        log.append("did finish launching")
        print(log.joined(separator: ", "))
        print("clicks:", clicks)
        NSApplication.shared()!.terminate(nil)   // ends the process
    }
}

// a data source: the table asks for the number of rows and for the value of a cell (`id`, which the Swift method
// returns as `Any?`)
final class Source: NSObject, NSTableViewDataSource {
    var asked = 0
    var values = 0

    func numberOfRows(in tableView: NSTableView) -> Int {
        asked += 1
        return 3
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        values += 1
        return "row".withCString { NSString(utf8String: $0)! }
    }
}

let app = NSApplication.shared()!
let source = Source()!
let table = NSTableView()!
table.dataSource = source
table.reloadData()
log.append("table has \(table.numberOfRows) rows, asked \(source.asked) times for the count and \(source.values) times for a value")
let controller = Controller()!
app.delegate = controller

let title = "Click".withCString { NSString(utf8String: $0)! }
let button = NSButton(title: title, target: controller, action: #selector(Controller.clicked(_:)))!
button.performClick(nil)
button.performClick(nil)

app.run()
