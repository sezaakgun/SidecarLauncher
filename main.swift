//
//  SidecarLauncher
//  CLI to connect/disconnect Sidecar devices.
//
//  Originally created by Jovany Ocasio
//  https://github.com/Ocasio-J/SidecarLauncher
//

import Foundation

// MARK: - CLI Types

enum Command: String {
    case devices
    case connect
    case disconnect
}

enum Option: String {
    case wired = "-wired"
}

// MARK: - SidecarCore Wrapper

class SidecarManager {
    private let manager: NSObject

    init() {
        guard dlopen("/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_LAZY) != nil else {
            fatal("SidecarCore framework failed to open")
        }
        guard let cls = NSClassFromString("SidecarDisplayManager") as? NSObject.Type,
              let mgr = cls.perform(Selector(("sharedManager")))?.takeUnretainedValue() as? NSObject else {
            fatal("Failed to initialize SidecarDisplayManager")
        }
        self.manager = mgr
    }

    var devices: [NSObject] {
        manager.perform(Selector(("devices")))?.takeUnretainedValue() as? [NSObject] ?? []
    }

    func name(of device: NSObject) -> String {
        device.perform(Selector(("name")))?.takeUnretainedValue() as? String ?? "Unknown"
    }

    func connect(to device: NSObject, wired: Bool = false, completion: @escaping @convention(block) (NSError?) -> Void) {
        if wired {
            guard let configCls = NSClassFromString("SidecarDisplayConfig") as? NSObject.Type else {
                fatal("SidecarDisplayConfig class not found")
            }
            let config = configCls.init()
            let selector = Selector(("setTransport:"))
            let imp = config.method(for: selector)
            let setTransport = unsafeBitCast(imp, to: (@convention(c) (Any?, Selector, Int64) -> Void).self)
            setTransport(config, selector, 2)

            let connectSel = Selector(("connectToDevice:withConfig:completion:"))
            let connectImp = manager.method(for: connectSel)
            let connectFn = unsafeBitCast(connectImp, to: (@convention(c) (Any?, Selector, Any?, Any?, Any?) -> Void).self)
            connectFn(manager, connectSel, device, config, completion)
        } else {
            _ = manager.perform(Selector(("connectToDevice:completion:")), with: device, with: completion)
        }
    }

    func disconnect(from device: NSObject, completion: @escaping @convention(block) (NSError?) -> Void) {
        _ = manager.perform(Selector(("disconnectFromDevice:completion:")), with: device, with: completion)
    }
}

// MARK: - Helpers

func fatal(_ message: String) -> Never {
    fputs("Error: \(message)\n", stderr)
    exit(1)
}

func printUsage() {
    print("""
    Usage: SidecarLauncher <command> [arguments]

    Commands:
        devices                          List reachable Sidecar-capable devices.
        connect <device_name> [-wired]   Connect to the named device.
        disconnect <device_name>         Disconnect from the named device.

    Options:
        -wired   Force a wired (USB) connection. Experimental — will not
                 fall back to wireless if the cable is disconnected.

    Exit Codes:
        0   Success
        1   Invalid input
        2   No reachable Sidecar devices detected
        3   Named device not found
        4   SidecarCore error
    """)
}

// MARK: - Main

let args = CommandLine.arguments

guard args.count > 1, let cmd = Command(rawValue: args[1].lowercased()) else {
    if args.count > 1 {
        fputs("Invalid command: \(args[1])\n", stderr)
    }
    printUsage()
    exit(1)
}

if (cmd == .connect || cmd == .disconnect) && args.count < 3 {
    fputs("Device name required.\n", stderr)
    printUsage()
    exit(1)
}

let sidecar = SidecarManager()
let devices = sidecar.devices

guard !devices.isEmpty else {
    fputs("No Sidecar-capable devices detected.\n", stderr)
    exit(2)
}

switch cmd {
case .devices:
    for device in devices {
        print(sidecar.name(of: device))
    }

case .connect, .disconnect:
    let targetName = args[2].lowercased()
    let wired = args.count > 3 && Option(rawValue: args[3].lowercased()) == .wired

    guard let device = devices.first(where: { sidecar.name(of: $0).lowercased() == targetName }) else {
        fputs("""
        "\(args[2])" not found. Available devices:
        \(devices.map { "  - \(sidecar.name(of: $0))" }.joined(separator: "\n"))
        Tip: apostrophes matter — \u{2018} vs \u{2019} are different characters.\n
        """, stderr)
        exit(3)
    }

    let group = DispatchGroup()
    let completion: @convention(block) (NSError?) -> Void = { error in
        defer { group.leave() }
        if let error {
            fputs("SidecarCore error: \(error)\n", stderr)
            exit(4)
        }
        print(cmd == .connect ? "Connected." : "Disconnected.")
    }

    group.enter()
    if cmd == .connect {
        sidecar.connect(to: device, wired: wired, completion: completion)
    } else {
        sidecar.disconnect(from: device, completion: completion)
    }
    group.wait()
}
