import Foundation

/// Toggle the current session's appearance independently of Switcharoo's own
/// theme and the Mac's automatic switching schedule. Resolve the private API
/// at runtime so a missing symbol only affects this command.
struct SystemAppearance {
    let isDark: () -> Bool
    let setDark: (Bool) -> Void

    static let current: Self? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let get = dlsym(handle, "SLSGetAppearanceThemeLegacy"),
              let set = dlsym(handle, "SLSSetAppearanceThemeNotifying") else { return nil }
        let read = unsafeBitCast(get, to: (@convention(c) () -> Bool).self)
        let write = unsafeBitCast(set, to: (@convention(c) (Bool, Bool) -> Void).self)
        return Self(isDark: { read() }, setDark: { write($0, true) })
    }()

    func toggle() {
        setDark(!isDark())
    }
}
