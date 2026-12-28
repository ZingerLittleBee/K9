import AppKit
import CoreGraphics
import Foundation
import IOSurface
import ObjectiveC

public enum K9SimulatorStreamState: Equatable {
    case idle
    case connecting
    case booting
    case shutdown
    case streaming(width: Int, height: Int)
    case unavailable(String)

    public var displayLabel: String {
        switch self {
        case .idle, .connecting: return String(localized: "Connecting…")
        case .booting: return String(localized: "Booting…")
        case .shutdown: return String(localized: "simulator.off", defaultValue: "Off")
        case .streaming: return String(localized: "Live")
        case .unavailable: return String(localized: "Unavailable")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .streaming: return .green
        case .idle, .connecting, .booting: return .blue
        case .shutdown: return .gray
        case .unavailable: return .red
        }
    }
}

@MainActor
public final class K9SimulatorBridge {
    public static let shared = K9SimulatorBridge()

    private static let touchTarget: UInt32 = 0x32
    private static let buttonTarget: UInt32 = 0x33

    private var loaded = false
    private var loadError: String?
    private var simKitHandle: UnsafeMutableRawPointer?
    private var serviceContext: NSObject?

    private typealias SharedContextFn = @convention(c) (AnyClass, Selector, NSString?, UnsafeMutablePointer<NSError?>?) -> AnyObject?
    private typealias DefaultDeviceSetFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> AnyObject?
    private typealias IndigoMouseFn = @convention(c) (
        UnsafePointer<CGPoint>,
        UnsafePointer<CGPoint>?,
        UInt32,
        Int32,
        CGFloat,
        CGFloat,
        UInt32
    ) -> UnsafeMutableRawPointer?
    private typealias IndigoButtonFn = @convention(c) (Int32, Int32, UInt32) -> UnsafeMutableRawPointer?
    private typealias IndigoKeyboardFn = @convention(c) (NSEvent) -> UnsafeMutableRawPointer?

    private var mouseFn: IndigoMouseFn?
    private var buttonFn: IndigoButtonFn?
    private var keyboardFn: IndigoKeyboardFn?

    private init() {}

    public func ensureLoaded() -> Result<Void, NSError> {
        if loaded {
            return .success(())
        }
        if let loadError {
            return .failure(NSError(domain: "K9SimulatorBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: loadError]))
        }

        let devDir = resolveDeveloperDir()
        let coreSimPath = URL(fileURLWithPath: "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator")
            .resolvingSymlinksInPath().path
        let simKitCandidates = [
            "\(devDir)/../SharedFrameworks/SimulatorKit.framework/SimulatorKit",
            "/Applications/Xcode.app/Contents/SharedFrameworks/SimulatorKit.framework/SimulatorKit"
        ]

        guard dlopen(coreSimPath, RTLD_NOW) != nil else {
            let msg = String(localized: "Couldn't load the simulator tools. Install Xcode, then retry.")
            loadError = msg
            return .failure(NSError(domain: "K9SimulatorBridge", code: 2, userInfo: [NSLocalizedDescriptionKey: msg]))
        }

        var handle: UnsafeMutableRawPointer?
        for candidate in simKitCandidates {
            let resolved = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().path
            if FileManager.default.fileExists(atPath: resolved), let h = dlopen(resolved, RTLD_NOW) {
                handle = h
                break
            }
        }
        simKitHandle = handle

        if let handle {
            if let sym = dlsym(handle, "IndigoHIDMessageForMouseNSEvent") {
                mouseFn = unsafeBitCast(sym, to: IndigoMouseFn.self)
            }
            if let sym = dlsym(handle, "IndigoHIDMessageForButton") {
                buttonFn = unsafeBitCast(sym, to: IndigoButtonFn.self)
            }
            if let sym = dlsym(handle, "IndigoHIDMessageForKeyboardNSEvent") {
                keyboardFn = unsafeBitCast(sym, to: IndigoKeyboardFn.self)
            }
        }

        guard let ctxCls = NSClassFromString("SimServiceContext") else {
            let msg = String(localized: "Couldn't load the simulator tools. This Xcode version isn't supported.")
            loadError = msg
            return .failure(NSError(domain: "K9SimulatorBridge", code: 3, userInfo: [NSLocalizedDescriptionKey: msg]))
        }

        let sel = NSSelectorFromString("sharedServiceContextForDeveloperDir:error:")
        guard let meta = object_getClass(ctxCls),
              let imp = class_getMethodImplementation(meta, sel)
        else {
            let msg = String(localized: "Couldn't load the simulator tools. This Xcode version isn't supported.")
            loadError = msg
            return .failure(NSError(domain: "K9SimulatorBridge", code: 4, userInfo: [NSLocalizedDescriptionKey: msg]))
        }

        let fn = unsafeBitCast(imp, to: SharedContextFn.self)
        var err: NSError?
        guard let ctx = fn(ctxCls, sel, devDir as NSString, &err) as? NSObject else {
            let msg = K9Failure.message(
                String(localized: "Couldn't load the simulator tools."),
                reason: err?.localizedDescription
            )
            loadError = msg
            return .failure(NSError(domain: "K9SimulatorBridge", code: 5, userInfo: [NSLocalizedDescriptionKey: msg]))
        }

        serviceContext = ctx
        loaded = true
        return .success(())
    }

    public func device(udid: String) -> NSObject? {
        guard case .success = ensureLoaded(), let ctx = serviceContext else { return nil }
        let dsSel = NSSelectorFromString("defaultDeviceSetWithError:")
        guard let imp = class_getMethodImplementation(type(of: ctx), dsSel) else { return nil }
        let dsFn = unsafeBitCast(imp, to: DefaultDeviceSetFn.self)
        var err: NSError?
        guard let deviceSet = dsFn(ctx, dsSel, &err) as? NSObject,
              let devices = deviceSet.value(forKey: "devices") as? [NSObject]
        else {
            return nil
        }

        let target = udid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return devices.first { device in
            let devId = (device.value(forKey: "UDID") as? UUID)?.uuidString.uppercased() ?? ""
            return devId == target
        }
    }

    public func deviceStateString(_ device: NSObject) -> String {
        (device.value(forKey: "stateString") as? String) ?? "Unknown"
    }

    public func makeHIDClient(for device: NSObject) -> NSObject? {
        guard let cls = NSClassFromString("SimulatorKit.SimDeviceLegacyHIDClient") as? NSObject.Type else {
            return nil
        }
        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithDevice:error:")
        guard let allocated = cls.perform(allocSel)?.takeUnretainedValue() as? NSObject,
              let imp = class_getMethodImplementation(type(of: allocated), initSel)
        else {
            return nil
        }
        typealias InitFn = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutablePointer<NSError?>?) -> AnyObject?
        let initFn = unsafeBitCast(imp, to: InitFn.self)
        var err: NSError?
        return initFn(allocated, initSel, device, &err) as? NSObject
    }

    public func sendHIDMessage(
        _ message: UnsafeMutableRawPointer,
        via hidClient: NSObject,
        onError: (() -> Void)? = nil
    ) {
        let sendSel = NSSelectorFromString("sendWithMessage:freeWhenDone:completionQueue:completion:")
        guard let imp = class_getMethodImplementation(type(of: hidClient), sendSel) else {
            free(message)
            return
        }
        typealias SendFn = @convention(c) (
            AnyObject,
            Selector,
            UnsafeMutableRawPointer,
            ObjCBool,
            DispatchQueue?,
            (@convention(block) (NSError?) -> Void)?
        ) -> Void
        let sendFn = unsafeBitCast(imp, to: SendFn.self)
        if let onError {
            sendFn(hidClient, sendSel, message, ObjCBool(true), DispatchQueue.main) { err in
                if err != nil {
                    onError()
                }
            }
        } else {
            sendFn(hidClient, sendSel, message, ObjCBool(true), nil, nil)
        }
    }

    public func sendMouseTouch(
        normalizedPoint: CGPoint,
        eventType: NSEvent.EventType,
        edge: UInt32 = 0,
        via hidClient: NSObject,
        onError: (() -> Void)? = nil
    ) {
        guard let mouseFn else { return }
        var p = CGPoint(
            x: min(max(normalizedPoint.x, 0), 1),
            y: min(max(normalizedPoint.y, 0), 1)
        )
        guard let msg = mouseFn(&p, nil, Self.touchTarget, Int32(eventType.rawValue), 1.0, 1.0, edge) else {
            return
        }
        sendHIDMessage(msg, via: hidClient, onError: onError)
    }

    public func sendSwipeHome(via hidClient: NSObject, onError: (() -> Void)? = nil) {
        guard mouseFn != nil else { return }
        let steps = 10
        let startY: CGFloat = 0.99
        let endY: CGFloat = 0.34
        sendMouseTouch(
            normalizedPoint: CGPoint(x: 0.5, y: startY),
            eventType: .leftMouseDown,
            edge: 3,
            via: hidClient,
            onError: onError
        )
        for i in 1...steps {
            let delay = Double(i) * 0.015
            let y = startY + (endY - startY) * (CGFloat(i) / CGFloat(steps))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.sendMouseTouch(
                    normalizedPoint: CGPoint(x: 0.5, y: y),
                    eventType: .leftMouseDown,
                    edge: 3,
                    via: hidClient
                )
            }
        }
        let endDelay = Double(steps + 1) * 0.015
        DispatchQueue.main.asyncAfter(deadline: .now() + endDelay) { [weak self] in
            self?.sendMouseTouch(
                normalizedPoint: CGPoint(x: 0.5, y: endY),
                eventType: .leftMouseUp,
                edge: 3,
                via: hidClient
            )
        }
    }

    public func sendButton(source: Int32, down: Bool, via hidClient: NSObject, onError: (() -> Void)? = nil) {
        guard let buttonFn else { return }
        let op: Int32 = down ? 1 : 2
        guard let msg = buttonFn(source, op, Self.buttonTarget) else { return }
        sendHIDMessage(msg, via: hidClient, onError: onError)
    }

    public func pressButton(source: Int32, via hidClient: NSObject, onError: (() -> Void)? = nil) {
        sendButton(source: source, down: true, via: hidClient, onError: onError)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            self?.sendButton(source: source, down: false, via: hidClient)
        }
    }

    public func sendKeyboardEvent(_ event: NSEvent, via hidClient: NSObject, onError: (() -> Void)? = nil) {
        guard let keyboardFn else { return }
        guard let msg = keyboardFn(event) else { return }
        sendHIDMessage(msg, via: hidClient, onError: onError)
    }

    public func bootSimulator(udid: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
                proc.arguments = ["simctl", "boot", udid]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    continuation.resume(returning: proc.terminationStatus == 0)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    public func openInSimulatorApp(udid: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", "Simulator", "--args", "-CurrentDeviceUDID", udid]
            try? proc.run()
        }
    }

    private func resolveDeveloperDir() -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        proc.arguments = ["-p"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            if let str = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !str.isEmpty
            {
                return str
            }
        }
        return "/Applications/Xcode.app/Contents/Developer"
    }
}

@MainActor
public final class K9SimulatorScreenSession {
    public var onSurfaceUpdate: ((IOSurface) -> Void)?
    public var onStateChange: ((K9SimulatorStreamState) -> Void)?

    public private(set) var hidClient: NSObject?
    public private(set) var currentSurface: IOSurface?
    public private(set) var state: K9SimulatorStreamState = .idle {
        didSet {
            if oldValue != state {
                onStateChange?(state)
            }
        }
    }

    private let udid: String
    private var device: NSObject?
    private var registeredPorts: [(NSObject, NSUUID)] = []
    private var pollTimer: Timer?
    private var stopped = false
    private let callbackQueue = DispatchQueue(label: "dev.bybee.k9.simulator.screen", qos: .userInteractive)

    public init(udid: String) {
        self.udid = udid
    }

    public func start() {
        stopped = false
        state = .connecting
        attachNow()
    }

    public func stop() {
        stopped = true
        pollTimer?.invalidate()
        pollTimer = nil
        unregisterAllPorts()
        hidClient = nil
        device = nil
        currentSurface = nil
        state = .idle
    }

    public func bootAndConnect() {
        guard !stopped else { return }
        state = .booting
        Task { @MainActor in
            _ = await K9SimulatorBridge.shared.bootSimulator(udid: udid)
            if !stopped {
                scheduleRetry(interval: 0.8)
            }
        }
    }

    public func activeHIDClient() -> NSObject? {
        if let hidClient {
            return hidClient
        }
        guard let dev = device else { return nil }
        let fresh = K9SimulatorBridge.shared.makeHIDClient(for: dev)
        hidClient = fresh
        return fresh
    }

    public func invalidateHIDClient() {
        hidClient = nil
    }

    public func pressHome(useClassicButton: Bool = false) {
        guard let client = activeHIDClient() else { return }
        if useClassicButton {
            K9SimulatorBridge.shared.pressButton(source: 0, via: client) { [weak self] in
                self?.invalidateHIDClient()
            }
        } else {
            K9SimulatorBridge.shared.sendSwipeHome(via: client) { [weak self] in
                self?.invalidateHIDClient()
            }
        }
    }

    public func pressLock() {
        guard let client = activeHIDClient() else { return }
        K9SimulatorBridge.shared.pressButton(source: 1, via: client) { [weak self] in
            self?.invalidateHIDClient()
        }
    }

    public func copyScreenshotToClipboard() -> Bool {
        guard let surface = currentSurface else { return false }
        let ciImage = CIImage(ioSurface: surface)
        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            return false
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let pngData = rep.representation(using: .png, properties: [:]) {
            pasteboard.setData(pngData, forType: .png)
            return true
        }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: surface.width, height: surface.height))
        return pasteboard.writeObjects([nsImage])
    }

    private func attachNow() {
        guard !stopped else { return }
        let bridge = K9SimulatorBridge.shared
        switch bridge.ensureLoaded() {
        case .failure(let err):
            state = .unavailable(err.localizedDescription)
            return
        case .success:
            break
        }

        guard let dev = bridge.device(udid: udid) else {
            state = .unavailable(String(localized: "Couldn't find this simulator on this Mac."))
            return
        }

        device = dev
        let stateStr = bridge.deviceStateString(dev)
        if stateStr == "Shutdown" {
            unregisterAllPorts()
            hidClient = nil
            currentSurface = nil
            state = .shutdown
            scheduleRetry(interval: 2.0)
            return
        }
        if stateStr != "Booted" {
            state = .booting
            scheduleRetry(interval: 0.8)
            return
        }

        if hidClient == nil {
            hidClient = bridge.makeHIDClient(for: dev)
        }

        if registeredPorts.isEmpty {
            subscribeToDevicePorts(dev)
        }

        if currentSurface == nil {
            if let existing = findActiveSurface(on: dev) {
                deliverSurface(existing)
            } else {
                scheduleRetry(interval: 0.6)
            }
        }
    }

    private func scheduleRetry(interval: TimeInterval) {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.attachNow()
            }
        }
    }

    private func findActiveSurface(on device: NSObject) -> IOSurface? {
        guard let io = device.value(forKey: "io") as? NSObject,
              let ports = io.value(forKey: "ioPorts") as? [NSObject],
              let surfaceProto = objc_getProtocol("SimDisplayIOSurfaceRenderable")
        else {
            return nil
        }

        let descSel = NSSelectorFromString("descriptor")
        let fbSel = NSSelectorFromString("framebufferSurface")
        let maskedSel = NSSelectorFromString("maskedFramebufferSurface")

        for port in ports {
            guard port.responds(to: descSel),
                  let desc = port.perform(descSel)?.takeUnretainedValue() as? NSObject,
                  desc.conforms(to: surfaceProto)
            else {
                continue
            }
            if desc.responds(to: fbSel),
               let fb = desc.perform(fbSel)?.takeUnretainedValue() as? IOSurface,
               fb.width > 0, fb.height > 0
            {
                return fb
            }
            if desc.responds(to: maskedSel),
               let masked = desc.perform(maskedSel)?.takeUnretainedValue() as? IOSurface,
               masked.width > 0, masked.height > 0
            {
                return masked
            }
        }
        return nil
    }

    private func subscribeToDevicePorts(_ device: NSObject) {
        guard let io = device.value(forKey: "io") as? NSObject,
              let ports = io.value(forKey: "ioPorts") as? [NSObject],
              let surfaceProto = objc_getProtocol("SimDisplayIOSurfaceRenderable")
        else {
            return
        }

        let descSel = NSSelectorFromString("descriptor")
        let regScreenSel = NSSelectorFromString("registerScreenCallbacksWithUUID:callbackQueue:frameCallback:surfacesChangedCallback:propertiesChangedCallback:")
        let regSurfSel = NSSelectorFromString("registerCallbackWithUUID:ioSurfacesChangeCallback:")

        typealias RegScreenFn = @convention(c) (
            AnyObject,
            Selector,
            NSUUID,
            DispatchQueue,
            @escaping @convention(block) () -> Void,
            @escaping @convention(block) (IOSurface?, IOSurface?) -> Void,
            @escaping @convention(block) (AnyObject?) -> Void
        ) -> Void

        typealias RegSurfFn = @convention(c) (
            AnyObject,
            Selector,
            NSUUID,
            @escaping @convention(block) (IOSurface?, IOSurface?) -> Void
        ) -> Void

        for port in ports {
            guard port.responds(to: descSel),
                  let desc = port.perform(descSel)?.takeUnretainedValue() as? NSObject,
                  desc.conforms(to: surfaceProto)
            else {
                continue
            }

            let uuid = NSUUID()
            if desc.responds(to: regScreenSel),
               let imp = class_getMethodImplementation(type(of: desc), regScreenSel)
            {
                let regFn = unsafeBitCast(imp, to: RegScreenFn.self)
                regFn(
                    desc,
                    regScreenSel,
                    uuid,
                    callbackQueue,
                    { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self, !self.stopped, let surface = self.currentSurface else { return }
                            self.onSurfaceUpdate?(surface)
                        }
                    },
                    { [weak self] fb, masked in
                        let chosen = (fb.map { $0.width > 0 ? $0 : nil } ?? nil)
                            ?? (masked.map { $0.width > 0 ? $0 : nil } ?? nil)
                        guard let chosen else { return }
                        Task { @MainActor [weak self] in
                            self?.deliverSurface(chosen)
                        }
                    },
                    { _ in }
                )
                registeredPorts.append((desc, uuid))
            } else if desc.responds(to: regSurfSel),
                      let imp = class_getMethodImplementation(type(of: desc), regSurfSel)
            {
                let regFn = unsafeBitCast(imp, to: RegSurfFn.self)
                regFn(desc, regSurfSel, uuid) { [weak self] fb, masked in
                    let chosen = (fb.map { $0.width > 0 ? $0 : nil } ?? nil)
                        ?? (masked.map { $0.width > 0 ? $0 : nil } ?? nil)
                    guard let chosen else { return }
                    Task { @MainActor [weak self] in
                        self?.deliverSurface(chosen)
                    }
                }
                registeredPorts.append((desc, uuid))
            }
        }
    }

    private func deliverSurface(_ surface: IOSurface) {
        guard !stopped else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        currentSurface = surface
        state = .streaming(width: surface.width, height: surface.height)
        onSurfaceUpdate?(surface)
    }

    private func unregisterAllPorts() {
        let unregScreenSel = NSSelectorFromString("unregisterScreenCallbacksWithUUID:")
        let unregSurfSel = NSSelectorFromString("unregisterIOSurfacesChangeCallbackWithUUID:")
        for (desc, uuid) in registeredPorts {
            if desc.responds(to: unregScreenSel) {
                _ = desc.perform(unregScreenSel, with: uuid)
            } else if desc.responds(to: unregSurfSel) {
                _ = desc.perform(unregSurfSel, with: uuid)
            }
        }
        registeredPorts.removeAll()
    }
}
