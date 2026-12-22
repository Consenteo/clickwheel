import AppKit

/// Talks to Music and Spotify with raw Apple Events. Unlike NSAppleScript this
/// is safe off the main thread and has no compile step.
struct ScriptableApp {
    let bundleID: String

    struct Failure: Error {
        let status: Int
        var notAllowed: Bool { status == -1743 }
        var notRunning: Bool { status == -600 || status == -609 }
    }

    var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    /// Opens the player behind everything else and waits until it answers.
    func launchIfNeeded(answering probe: String) throws {
        guard !isRunning else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { throw Failure(status: -600) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.4)
            guard isRunning else { continue }
            do { _ = try get(.property(probe)); return }
            catch let f as Failure where f.notAllowed { throw f }
            catch { continue }
        }
        throw Failure(status: -600)
    }

    @discardableResult
    func send(_ event: String, _ direct: NSAppleEventDescriptor? = nil, _ params: [String: NSAppleEventDescriptor] = [:],
              timeout: TimeInterval = 8) throws -> NSAppleEventDescriptor? {
        precondition(event.utf8.count == 8)
        let e = NSAppleEventDescriptor.appleEvent(
            withEventClass: String(event.prefix(4)).fourCC, eventID: String(event.suffix(4)).fourCC,
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let direct { e.setParam(direct, forKeyword: "----".fourCC) }
        for (key, value) in params { e.setParam(value, forKeyword: key.fourCC) }
        let reply: NSAppleEventDescriptor
        do { reply = try e.sendEvent(options: [.waitForReply, .canInteract], timeout: timeout) }
        catch { throw Failure(status: (error as NSError).code) }
        if let n = reply.paramDescriptor(forKeyword: "errn".fourCC)?.int32Value, n != 0 { throw Failure(status: Int(n)) }
        return reply.paramDescriptor(forKeyword: "----".fourCC)
    }

    func get(_ object: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? { try send("coregetd", object) }
    func set(_ object: NSAppleEventDescriptor, _ value: NSAppleEventDescriptor) throws { try send("coresetd", object, ["data": value]) }
}

extension NSAppleEventDescriptor {
    static func specifier(want: String, form: String, data: NSAppleEventDescriptor, of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let r = NSAppleEventDescriptor.record()
        r.setDescriptor(.init(typeCode: want.fourCC), forKeyword: "want".fourCC)
        r.setDescriptor(.init(enumCode: form.fourCC), forKeyword: "form".fourCC)
        r.setDescriptor(data, forKeyword: "seld".fourCC)
        r.setDescriptor(container ?? .null(), forKeyword: "from".fourCC)
        return r.coerce(toDescriptorType: "obj ".fourCC) ?? r
    }
    static func property(_ code: String, of container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        specifier(want: "prop", form: "prop", data: .init(typeCode: code.fourCC), of: container)
    }
    static func element(_ type: String, _ index: Int32, of container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        specifier(want: type, form: "indx", data: .init(int32: index), of: container)
    }
    /// `first <type> whose <property> is <text>`
    static func first(_ type: String, where property: String, is text: String, of container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        let test = NSAppleEventDescriptor.record()
        test.setDescriptor(.init(enumCode: "=   ".fourCC), forKeyword: "relo".fourCC)
        let examined = NSAppleEventDescriptor(descriptorType: "exmn".fourCC, data: nil) ?? .null()
        test.setDescriptor(.property(property, of: examined), forKeyword: "obj1".fourCC)
        test.setDescriptor(.init(string: text), forKeyword: "obj2".fourCC)
        let matches = specifier(want: type, form: "test", data: test.coerce(toDescriptorType: "cmpd".fourCC) ?? test, of: container)
        return element(type, 1, of: matches)
    }
}

extension String {
    var fourCC: FourCharCode { utf8.reduce(0) { $0 << 8 + FourCharCode($1) } }
}
