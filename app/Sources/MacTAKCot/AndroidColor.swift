// AndroidColor.swift — android.graphics.Color.parseColor, which ATAK 5.5
// reads colour strings with: the Overlay Manager's icon tints and
// Icon2525cIconAdapter.teamToColor's fallback for a team it doesn't list.
// One port, so the two can't drift apart again (smell audit S4).

/// Android's `Color` names and its `parseColor`.
public enum AndroidColor {
    /// `Color.sColorNameMap`: every name `parseColor` knows, lowercase.
    static let names: [String: UInt32] = [
        "black": 0xFF00_0000, "darkgray": 0xFF44_4444, "gray": 0xFF88_8888, "lightgray": 0xFFCC_CCCC,
        "white": 0xFFFF_FFFF, "red": 0xFFFF_0000, "green": 0xFF00_FF00, "blue": 0xFF00_00FF,
        "yellow": 0xFFFF_FF00, "cyan": 0xFF00_FFFF, "magenta": 0xFFFF_00FF, "aqua": 0xFF00_FFFF,
        "fuchsia": 0xFFFF_00FF, "darkgrey": 0xFF44_4444, "grey": 0xFF88_8888, "lightgrey": 0xFFCC_CCCC,
        "lime": 0xFF00_FF00, "maroon": 0xFF80_0000, "navy": 0xFF00_0080, "olive": 0xFF80_8000,
        "purple": 0xFF80_0080, "silver": 0xFFC0_C0C0, "teal": 0xFF00_8080,
    ]

    /// `Color.parseColor`: `#RRGGBB` (opaque) or `#AARRGGBB`, else a name
    /// in any case. nil where Android throws `IllegalArgumentException`.
    /// The hex is read as Android's `Long.parseLong(…, 16)` reads it, sign
    /// included, and kept to its low 32 bits as its `(int)` cast does.
    public static func parseColor(_ string: String) -> UInt32? {
        guard string.hasPrefix("#") else { return names[string.lowercased()] }
        guard let value = Int64(string.dropFirst(), radix: 16) else { return nil }
        switch string.count {
        case 7: return UInt32(truncatingIfNeeded: value | 0xFF00_0000)
        case 9: return UInt32(truncatingIfNeeded: value)
        default: return nil
        }
    }
}
