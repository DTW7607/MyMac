import AppKit
import Carbon
import RemoteProtocol

enum ShortcutIcons {
    /// Only called from the serial control queue. No names, inputs or scripts
    /// from the phone are interpolated. The IDs are canonical local UUIDs.
    static func read(_ ids: [UUID]) -> [ShortcutArtwork] {
        guard !ids.isEmpty else { return [] }
        // Foreground prefetch must never trigger a consent prompt.
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.shortcuts.events")
        let access = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
        if access == procNotFound {
            // The events helper may have exited since the last refresh.
            // Start it without activating the Shortcuts app or requesting consent.
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Library/CoreServices/Shortcuts Events.app"),
                                               configuration: options, completionHandler: nil)
            return []
        }
        guard access == noErr else { return [] }
        let keys = ids.map { "\"\($0.uuidString)\"" }.joined(separator: ", ")
        let source = """
        set icons to {}
        with timeout of 2 seconds
            tell application "Shortcuts Events"
                repeat with keyID in {\(keys)}
                    try
                        set itemRef to shortcut id (contents of keyID)
                        set end of icons to {id of itemRef, color of itemRef, icon of itemRef}
                    on error errorMessage number errorCode
                        if errorCode is -1743 or errorCode is -1712 then return icons
                    end try
                end repeat
            end tell
        end timeout
        return icons
        """
        // NSAppleScript belongs on the main thread. Decode the TIFFs off it.
        let images: [(UUID, UInt32, Data)] = DispatchQueue.main.sync {
            guard let script = NSAppleScript(source: source) else { return [] }
            let list = script.executeAndReturnError(nil)
            return (0..<min(ids.count, list.numberOfItems)).compactMap { offset in
                guard let entry = list.atIndex(offset + 1),
                      let text = entry.atIndex(1)?.stringValue, let id = UUID(uuidString: text), ids.contains(id),
                      let components = entry.atIndex(2), components.numberOfItems == 3,
                      let image = entry.atIndex(3) else { return nil }
                var rgb: UInt32 = 0
                for index in 1...3 {
                    guard let value = components.atIndex(index)?.int32Value, (0...65535).contains(value) else { return nil }
                    rgb = rgb << 8 | UInt32((value + 128) / 257)
                }
                return (id, rgb, image.data)
            }
        }
        return images.compactMap { id, rgb, data in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let mask = glyphMask(image) else { return nil }
            return ShortcutArtwork(id: id, rgb: rgb, mask: mask)
        }
    }

    static func glyphMask(_ image: CGImage) -> Data? {
        let side = ShortcutArtwork.side * 3
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: format)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // Shortcuts Events returns a white glyph on an opaque, gradient tile.
        // Estimate each row's background from its darkest opaque sample.
        // Work in premultiplied RGB to suppress the rounded outer edge.
        var samples = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            let row = (y * side)..<((y + 1) * side)
            func minimum(_ i: Int) -> Int {
                Int(min(pixels[4 * i], pixels[4 * i + 1], pixels[4 * i + 2]))
            }
            let floor = row.filter { pixels[$0 * 4 + 3] > 248 }.map(minimum).min() ?? 255
            for i in row {
                let alpha = Int(pixels[i * 4 + 3])
                let white = floor < 245 ? (minimum(i) * 255 - alpha * floor) / (255 - floor) : 0
                samples[i] = UInt8(clamping: white)
            }
        }
        // The glyph occupies about half the original tile. Trim its padding
        // before packing so the white shape fills the icon in the phone UI.
        var radius = 0
        for index in samples.indices where samples[index] > 96 {
            radius = max(radius, abs(index % side - side / 2), abs(index / side - side / 2))
        }
        guard radius > 0 else { return nil }
        radius = min(side / 2, radius + 3)
        let output = ShortcutArtwork.side
        func range(_ coordinate: Int) -> Range<Int> {
            let start = side / 2 - radius
            let lower = start + coordinate * 2 * radius / output
            let upper = start + (coordinate + 1) * 2 * radius / output
            return lower..<max(lower + 1, upper)
        }
        var mask = Data(capacity: output * output / 4)
        var byte: UInt8 = 0
        for i in 0..<(output * output) {
            let rows = range(i / output), columns = range(i % output)
            var sum = 0
            for y in rows {
                for x in columns { sum += Int(samples[y * side + x]) }
            }
            let average = sum / (rows.count * columns.count)
            byte = byte << 2 | UInt8((average + 42) / 85)
            if i % 4 == 3 { mask.append(byte) }
        }
        guard mask.contains(where: { $0 != 0 }), mask.contains(where: { $0 != 255 }) else { return nil }
        return mask
    }
}
