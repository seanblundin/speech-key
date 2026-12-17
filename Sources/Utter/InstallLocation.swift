import AppKit

/// Speech Key opened straight from the download, without being dragged into Applications.
///
/// The download is a disk image: a window with the app and a shortcut to Applications. Someone who
/// double-clicks the app in that window gets a working Speech Key that is gone after a restart
/// (not in the Dock, not in Applications, not in Spotlight), that can't start at login and that
/// the updater refuses to update. A first outside user had exactly this on 2026-12-16 and went
/// back to the download every time. So at launch a copy running from there offers to move itself.
enum InstallLocation {
    /// True when the app at `path` is somewhere it can't stay: on a read-only volume (the disk
    /// image), or in the scrambled read-only place macOS runs a just-downloaded app from.
    static func isTemporary(_ path: String = Bundle.main.bundlePath) -> Bool {
        guard path.hasSuffix(".app") else { return false }   // a bare binary in a build folder
        if path.contains("/AppTranslocation/") { return true }
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return false }
        return fs.f_flags & UInt32(MNT_RDONLY) != 0
    }

    /// One line for a problem report: where this copy runs from, without the user's name in it.
    static var described: String {
        let path = Bundle.main.bundlePath
        if path.contains("/AppTranslocation/") { return "the download (not moved to Applications)" }
        if isTemporary(path) { return "a disk image (not moved to Applications)" }
        if path.hasPrefix("/Applications/") { return "Applications" }
        if path.hasPrefix(NSHomeDirectory() + "/Applications/") { return "Applications in the home folder" }
        return "another folder"
    }

    struct Copy: Equatable {
        let url: URL
        let build: Int
    }

    static func build(of app: URL) -> Int? {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return (info["CFBundleVersion"] as? String).flatMap { Int($0) }
    }

    static func bundleID(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }

    static var applicationFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")]
    }

    /// A copy of this app already in one of `folders`.
    static func installed(named name: String, bundleID: String, in folders: [URL] = applicationFolders) -> Copy? {
        for folder in folders {
            let url = folder.appendingPathComponent(name)
            if Self.bundleID(of: url) == bundleID, let build = build(of: url) { return Copy(url: url, build: build) }
        }
        return nil
    }

    enum Plan: Equatable {
        /// Nothing to do: this copy is somewhere it can stay.
        case stay
        /// The same or a newer Speech Key is already installed: open that one, change nothing.
        case openInstalled(URL)
        /// Offer to move this copy to `to`. `replacing` is true when an older copy is there.
        case offerMove(to: URL, replacing: Bool)
    }

    static func plan(temporary: Bool, name: String, build: Int, installed: Copy?, folders: [URL] = applicationFolders,
                     canWrite: (URL) -> Bool = { FileManager.default.isWritableFile(atPath: $0.path) }) -> Plan {
        guard temporary else { return .stay }
        if let installed {
            return installed.build >= build ? .openInstalled(installed.url) : .offerMove(to: installed.url, replacing: true)
        }
        // Applications for everyone when this user may write there, else the one in their home folder.
        let folder = folders.first(where: canWrite) ?? folders.last!
        return .offerMove(to: folder.appendingPathComponent(name), replacing: false)
    }

    /// Copies the app at `source` to `destination`. An older copy there is handed to `retire`
    /// first (the Trash, in the real app), and only once the new copy is whole beside it.
    static func install(from source: URL, to destination: URL, retire: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let arriving = folder.appendingPathComponent(".\(destination.lastPathComponent).arriving")
        try? fm.removeItem(at: arriving)
        try fm.copyItem(at: source, to: arriving)
        // The copy carries the "just downloaded" mark of the original. The user already said yes
        // to opening this app, and with the mark left on macOS would run the copy from the same
        // scrambled read-only place again, so it could never update and would ask to move forever.
        let unmark = Process()
        unmark.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        unmark.arguments = ["-dr", "com.apple.quarantine", arriving.path]
        unmark.standardError = FileHandle.nullDevice
        try? unmark.run()
        unmark.waitUntilExit()
        if fm.fileExists(atPath: destination.path) { try retire(destination) }
        try fm.moveItem(at: arriving, to: destination)
    }

    /// The mounted download that holds this app, to put away once the app has left it.
    static func downloadVolume(named name: String, bundleID: String) -> URL? {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsReadOnlyKey], options: []) ?? []
        return volumes.first { volume in
            guard volume.path != "/", (try? volume.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true else { return false }
            return Self.bundleID(of: volume.appendingPathComponent(name)) == bundleID
        }
    }

    /// Opens the app at `app` once this copy has quit, then puts the download away. The caller quits.
    static func handOver(to app: URL, ejecting volume: URL?) {
        let wait = Process()
        wait.executableURL = URL(fileURLWithPath: "/bin/sh")
        wait.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; open "$2"; [ -n "$3" ] && hdiutil detach "$3" -quiet"#,
                          "sh", String(ProcessInfo.processInfo.processIdentifier), app.path, volume?.path ?? ""]
        wait.standardOutput = FileHandle.nullDevice
        wait.standardError = FileHandle.nullDevice
        try? wait.run()
    }

    /// At launch. Returns true when this copy is handing over to another and must quit now.
    @MainActor static func settleAtLaunch() -> Bool {
        let me = Bundle.main
        guard isTemporary(me.bundlePath), let id = me.bundleIdentifier else { return false }
        let name = me.bundleURL.lastPathComponent
        let build = (me.infoDictionary?["CFBundleVersion"] as? String).flatMap { Int($0) } ?? 0
        let volume = downloadVolume(named: name, bundleID: id)

        // A Speech Key that lives somewhere proper is already running: bring that one up.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first { $0 != .current && $0.bundleURL.map { !isTemporary($0.path) } == true }
        if let other = running?.bundleURL {
            UtterLog.write("opened from the download while an installed Speech Key was running; opening that one")
            handOver(to: other, ejecting: volume)
            return true
        }

        switch plan(temporary: true, name: name, build: build, installed: installed(named: name, bundleID: id)) {
        case .stay:
            return false
        case .openInstalled(let url):
            UtterLog.write("opened from the download; the installed Speech Key is the same or newer, opening that one")
            handOver(to: url, ejecting: volume)
            return true
        case .offerMove(let destination, let replacing):
            let alert = NSAlert()
            alert.messageText = "Move Speech Key to your Applications folder?"
            alert.informativeText = "It’s running from the download right now. From there it’s gone after a restart, and it can’t update itself."
                + (replacing ? " This replaces the older Speech Key in Applications." : "")
            alert.addButton(withTitle: "Move to Applications")
            alert.addButton(withTitle: "Not Now")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else {
                UtterLog.write("running from the download; offered to move to Applications, answer: not now")
                return false
            }
            do {
                try install(from: me.bundleURL, to: destination) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
                UtterLog.write("moved from the download to \(destination.path.hasPrefix("/Applications/") ? "Applications" : "Applications in the home folder")\(replacing ? ", older copy to the Trash" : "")")
                handOver(to: destination, ejecting: volume)
                return true
            } catch {
                UtterLog.write("couldn't move to Applications: \(error.localizedDescription)")
                let sorry = NSAlert()
                sorry.messageText = "Speech Key couldn’t move itself."
                sorry.informativeText = "You can do it by hand: in the Speech Key window that opened with the download, drag Speech Key onto the Applications folder. Then open it from Applications."
                sorry.addButton(withTitle: "OK")
                sorry.runModal()
                return false
            }
        }
    }

    /// `SpeechKey --test-install <app> <folder>`: what the launch check decides for the copy at
    /// <app> if <folder> were Applications, then the move itself into <folder>. Nothing is shown,
    /// nothing is opened or ejected, and a replaced copy goes to <folder>-replaced, not the Trash.
    static func runTest(app: String, folder: String) {
        let source = URL(fileURLWithPath: app), folderURL = URL(fileURLWithPath: folder)
        let name = source.lastPathComponent
        guard let id = bundleID(of: source), let build = build(of: source) else { print("not an app: \(app)"); return }
        let temporary = isTemporary(source.path)
        let found = installed(named: name, bundleID: id, in: [folderURL])
        let decided = plan(temporary: temporary, name: name, build: build, installed: found, folders: [folderURL])
        print("temporary: \(temporary); build \(build); already there: \(found.map { "build \($0.build)" } ?? "nothing"); plan: \(decided)")
        print("download volume: \(downloadVolume(named: name, bundleID: id)?.path ?? "none found")")
        guard case .offerMove(let destination, _) = decided else { return }
        do {
            try install(from: source, to: destination) { old in
                let pile = URL(fileURLWithPath: folder + "-replaced")
                try FileManager.default.createDirectory(at: pile, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: old, to: pile.appendingPathComponent("\(Self.build(of: old) ?? 0)-\(name)"))
            }
            print("moved: build \(Self.build(of: destination) ?? -1) is now at \(destination.path); temporary there: \(isTemporary(destination.path))")
        } catch {
            print("move failed: \(error.localizedDescription)")
        }
    }
}
