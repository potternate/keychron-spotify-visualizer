// SPDX-License-Identifier: MIT
import Foundation
import IOKit.hid
import IOKit.pwr_mgt

@_silgen_name("open_keychron") private func openKeyboardDevice(_ vendor: UInt16, _ product: UInt16) -> Unmanaged<IOHIDDevice>?
@_silgen_name("keychron_brightness") func brightness(_ device: IOHIDDevice, _ value: UInt8) -> Int32

func openConfiguredKeyboard() -> IOHIDDevice? {
    openKeyboardDevice(settings.keyboardVendorID, settings.keyboardProductID)?.takeRetainedValue()
}

final class KeyboardPower {
    private var root: io_connect_t = 0
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private let onSleep: () -> Void
    private let onWake: () -> Void

    init(queue: DispatchQueue, onSleep: @escaping () -> Void, onWake: @escaping () -> Void) {
        self.onSleep = onSleep
        self.onWake = onWake
        root = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, {
            context, _, message, argument in
            guard let context else { return }
            let monitor = Unmanaged<KeyboardPower>.fromOpaque(context).takeUnretainedValue()
            let token = Int(bitPattern: argument)
            // IOKit common message IDs, whose C macros are unavailable in Swift.
            switch message {
            case 0xe0000270: // kIOMessageCanSystemSleep
                IOAllowPowerChange(monitor.root, token)
            case 0xe0000280: // kIOMessageSystemWillSleep
                monitor.onSleep()
                IOAllowPowerChange(monitor.root, token)
            case 0xe0000300: // kIOMessageSystemHasPoweredOn
                monitor.onWake()
            default:
                break
            }
        }, &notifier)
        if root != 0, let port {
            IONotificationPortSetDispatchQueue(port, queue)
        } else {
            FileHandle.standardError.write(Data("Could not subscribe to Mac sleep and wake events.\n".utf8))
        }
    }

    deinit {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if let port { IONotificationPortDestroy(port) }
        if root != 0 { IOServiceClose(root) }
    }
}
