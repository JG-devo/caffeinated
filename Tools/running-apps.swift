#!/usr/bin/env swift
import AppKit

// Lists what NSWorkspace considers "running applications" — i.e. the exact view
// AppWatcher uses to decide if a watched app is alive. Differs from `ps` for
// multi-process / Electron apps (helpers and .appex extensions aren't listed).
//
// Usage:  swift Tools/running-apps.swift [filter]
//   filter: optional substring matched against bundle id or name (e.g. whatsapp)

let filter = CommandLine.arguments.dropFirst().first?.lowercased()

var matched = false
for app in NSWorkspace.shared.runningApplications {
    let id = app.bundleIdentifier ?? "nil"
    let name = app.localizedName ?? "nil"
    if let filter, !id.lowercased().contains(filter), !name.lowercased().contains(filter) {
        continue
    }
    matched = true
    print("\(name)  [\(id)]  pid=\(app.processIdentifier)  terminated=\(app.isTerminated)")
}
if !matched { print(filter.map { "No running apps match \"\($0)\"" } ?? "No running apps") }
