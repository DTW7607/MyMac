import CoreGraphics
import Darwin

/// DisplayServices is optional. Do not simulate a percentage by counting
/// brightness keystrokes on external displays without a readable level.
enum DisplayBrightness {
    private typealias Getter = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Setter = @convention(c) (UInt32, Float) -> Int32

    private static func access(_ percent: Int?) -> Int? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(32, &ids, &count) == .success,
              let display = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        else { return nil }
        defer { dlclose(library) }
        guard let read = dlsym(library, "DisplayServicesGetBrightness"),
              let write = dlsym(library, "DisplayServicesSetBrightness") else { return nil }
        let get = unsafeBitCast(read, to: Getter.self)
        var value: Float = 0
        guard get(display, &value) == 0, (0...1).contains(value) else { return nil }
        if let percent {
            guard (0...100).contains(percent),
                  unsafeBitCast(write, to: Setter.self)(display, Float(percent) / 100) == 0,
                  get(display, &value) == 0, (0...1).contains(value) else { return nil }
        }
        return Int((value * 100).rounded())
    }

    static func read() -> Int? { access(nil) }
    static func set(_ percent: Int) -> Int? { access(percent) }
}
