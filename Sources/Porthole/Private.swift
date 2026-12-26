import AppKit
import ApplicationServices

/// macOS has no public way to match an accessibility window to its window number, to tell which
/// desktop a window is on, or to bring forward a window on another desktop. These are the calls
/// other window tools use. Each is looked up by name, so if Apple removes one, only that feature goes.
enum Private {
    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let anywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT

    private static func find<T>(_ name: String, in library: UnsafeMutableRawPointer?, as type: T.Type) -> T? {
        dlsym(library, name).map { unsafeBitCast($0, to: type) }
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias Connection = @convention(c) () -> Int32
    private typealias SpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias DisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias GetProcess = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias PostEvent = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
    private typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError

    private static let getWindow = find("_AXUIElementGetWindow", in: anywhere, as: GetWindow.self)
    private static let connection = find("SLSMainConnectionID", in: skyLight, as: Connection.self)
    private static let spacesForWindows = find("SLSCopySpacesForWindows", in: skyLight, as: SpacesForWindows.self)
    private static let displaySpaces = find("SLSCopyManagedDisplaySpaces", in: skyLight, as: DisplaySpaces.self)
    private static let getProcess = find("GetProcessForPID", in: anywhere, as: GetProcess.self)
    private static let postEvent = find("SLPSPostEventRecordTo", in: skyLight, as: PostEvent.self)
    private static let setFront = find("_SLPSSetFrontProcessWithOptions", in: skyLight, as: SetFront.self)

    static func windowID(_ window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return getWindow?(window, &id) == .success && id != 0 ? id : nil
    }

    /// The windows that are on a desktop you can't currently see. Windows that an app has put away
    /// but kept in memory are on no desktop, so they are left out.
    static func onOtherDesktops(_ ids: [CGWindowID]) -> Set<CGWindowID> {
        guard !ids.isEmpty, let connection, let spacesForWindows, let displaySpaces else { return [] }
        let displays = displaySpaces(connection())?.takeRetainedValue() as? [[String: Any]] ?? []
        let visible = Set(displays.compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int })
        guard !visible.isEmpty else { return [] }
        return Set(ids.filter { id in
            let spaces = spacesForWindows(connection(), 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [Int] ?? []
            return !spaces.isEmpty && visible.isDisjoint(with: spaces)
        })
    }

    /// Brings one window forward, changing desktop if needed.
    static func bringForward(_ id: CGWindowID, pid: pid_t) -> Bool {
        var process = ProcessSerialNumber()
        guard let getProcess, let setFront, getProcess(pid, &process) == noErr else { return false }
        guard setFront(&process, id, 0x200) == .success else { return false } // 0x200: as if the user had clicked it.
        // That puts it on top, but it stays greyed out and without the keyboard until it is also told of the click.
        for kind in [UInt8(1), 2] { // Down, then up.
            var event = [UInt8](repeating: 0, count: 0xf8)
            event[0x04] = 0xf8
            event[0x08] = kind
            event[0x3a] = 0x10
            event.replaceSubrange(0x20..<0x30, with: repeatElement(0xff, count: 0x10))
            withUnsafeBytes(of: id) { event.replaceSubrange(0x3c..<0x40, with: $0) }
            _ = postEvent?(&process, &event)
        }
        return true
    }
}
