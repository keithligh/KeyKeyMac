import Foundation
import AppKit
#if canImport(KeyKeyEngineFFI)
import KeyKeyEngineFFI
#endif

// MARK: - macOS Carbon Virtual KeyCode -> OpenVanilla/KeyKey Canonical Key Translator

public struct MacKeyInput {
    public let keyCode: UInt16
    public let characters: String
    public let modifierFlags: NSEvent.ModifierFlags
    public let isKeyUp: Bool
    public let isFlagsChanged: Bool

    public init(
        keyCode: UInt16,
        characters: String = "",
        modifierFlags: NSEvent.ModifierFlags = [],
        isKeyUp: Bool = false,
        isFlagsChanged: Bool = false
    ) {
        self.keyCode = keyCode
        self.characters = characters
        self.modifierFlags = modifierFlags
        self.isKeyUp = isKeyUp
        self.isFlagsChanged = isFlagsChanged
    }

    public init(event: NSEvent) {
        self.keyCode = event.keyCode
        self.isFlagsChanged = (event.type == .flagsChanged)
        self.isKeyUp = (event.type == .keyUp)
        self.characters = (event.type == .keyDown || event.type == .keyUp) ? (event.characters ?? "") : ""
        self.modifierFlags = event.modifierFlags
    }
}

public enum MacKeyTranslator {
    // Carbon virtual key codes (ANSI US-QWERTY)
    public static let vkReturn: UInt16 = 36
    public static let vkKeypadDecimal: UInt16 = 65
    public static let vkKeypadMultiply: UInt16 = 67
    public static let vkKeypadPlus: UInt16 = 69
    public static let vkKeypadDivide: UInt16 = 75
    public static let vkKeypadEnter: UInt16 = 76
    public static let vkKeypadMinus: UInt16 = 78
    public static let vkKeypad0: UInt16 = 82
    public static let vkKeypad1: UInt16 = 83
    public static let vkKeypad2: UInt16 = 84
    public static let vkKeypad3: UInt16 = 85
    public static let vkKeypad4: UInt16 = 86
    public static let vkKeypad5: UInt16 = 87
    public static let vkKeypad6: UInt16 = 88
    public static let vkKeypad7: UInt16 = 89
    public static let vkKeypad8: UInt16 = 91
    public static let vkKeypad9: UInt16 = 92
    public static let vkSpace: UInt16 = 49
    public static let vkBackspace: UInt16 = 51
    public static let vkForwardDelete: UInt16 = 117
    public static let vkEscape: UInt16 = 53
    public static let vkTab: UInt16 = 48
    public static let vkLeft: UInt16 = 123
    public static let vkRight: UInt16 = 124
    public static let vkUp: UInt16 = 126
    public static let vkDown: UInt16 = 125
    public static let vkHome: UInt16 = 115
    public static let vkEnd: UInt16 = 119
    public static let vkPageUp: UInt16 = 116
    public static let vkPageDown: UInt16 = 121
    public static let vkBackslash: UInt16 = 42
    public static let vkComma: UInt16 = 43
    public static let vkPeriod: UInt16 = 47
    public static let vkLeftShift: UInt16 = 56
    public static let vkRightShift: UInt16 = 60
    public static let vkCapsLock: UInt16 = 57
    public static let vkLeftControl: UInt16 = 59
    public static let vkRightControl: UInt16 = 62
    public static let vkLeftOption: UInt16 = 58
    public static let vkRightOption: UInt16 = 61
    public static let vkLeftCommand: UInt16 = 55
    public static let vkRightCommand: UInt16 = 54

    public static let numpadAsciiMap: [UInt16: UInt8] = [
        vkKeypad0: UInt8(ascii: "0"),
        vkKeypad1: UInt8(ascii: "1"),
        vkKeypad2: UInt8(ascii: "2"),
        vkKeypad3: UInt8(ascii: "3"),
        vkKeypad4: UInt8(ascii: "4"),
        vkKeypad5: UInt8(ascii: "5"),
        vkKeypad6: UInt8(ascii: "6"),
        vkKeypad7: UInt8(ascii: "7"),
        vkKeypad8: UInt8(ascii: "8"),
        vkKeypad9: UInt8(ascii: "9"),
        vkKeypadDecimal: UInt8(ascii: "."),
        vkKeypadMultiply: UInt8(ascii: "*"),
        vkKeypadPlus: UInt8(ascii: "+"),
        vkKeypadDivide: UInt8(ascii: "/"),
        vkKeypadMinus: UInt8(ascii: "-")
    ]

    public static let ansiLetterMap: [UInt16: UInt8] = [
        0x00: UInt8(ascii: "a"), 0x0B: UInt8(ascii: "b"), 0x08: UInt8(ascii: "c"),
        0x02: UInt8(ascii: "d"), 0x0E: UInt8(ascii: "e"), 0x03: UInt8(ascii: "f"),
        0x05: UInt8(ascii: "g"), 0x04: UInt8(ascii: "h"), 0x22: UInt8(ascii: "i"),
        0x26: UInt8(ascii: "j"), 0x28: UInt8(ascii: "k"), 0x25: UInt8(ascii: "l"),
        0x2E: UInt8(ascii: "m"), 0x2D: UInt8(ascii: "n"), 0x1F: UInt8(ascii: "o"),
        0x23: UInt8(ascii: "p"), 0x0C: UInt8(ascii: "q"), 0x0F: UInt8(ascii: "r"),
        0x01: UInt8(ascii: "s"), 0x11: UInt8(ascii: "t"), 0x20: UInt8(ascii: "u"),
        0x09: UInt8(ascii: "v"), 0x0D: UInt8(ascii: "w"), 0x07: UInt8(ascii: "x"),
        0x10: UInt8(ascii: "y"), 0x06: UInt8(ascii: "z")
    ]

    public static let ansiSymbolMap: [UInt16: (UInt8, UInt8)] = [
        0x1D: (UInt8(ascii: "0"), UInt8(ascii: ")")),
        0x12: (UInt8(ascii: "1"), UInt8(ascii: "!")),
        0x13: (UInt8(ascii: "2"), UInt8(ascii: "@")),
        0x14: (UInt8(ascii: "3"), UInt8(ascii: "#")),
        0x15: (UInt8(ascii: "4"), UInt8(ascii: "$")),
        0x17: (UInt8(ascii: "5"), UInt8(ascii: "%")),
        0x16: (UInt8(ascii: "6"), UInt8(ascii: "^")),
        0x1A: (UInt8(ascii: "7"), UInt8(ascii: "&")),
        0x1C: (UInt8(ascii: "8"), UInt8(ascii: "*")),
        0x19: (UInt8(ascii: "9"), UInt8(ascii: "(")),
        0x18: (UInt8(ascii: "="), UInt8(ascii: "+")),
        0x1B: (UInt8(ascii: "-"), UInt8(ascii: "_")),
        0x1E: (UInt8(ascii: "]"), UInt8(ascii: "}")),
        0x21: (UInt8(ascii: "["), UInt8(ascii: "{")),
        0x27: (UInt8(ascii: "'"), UInt8(ascii: "\"")),
        0x29: (UInt8(ascii: ";"), UInt8(ascii: ":")),
        0x2A: (UInt8(ascii: "\\"), UInt8(ascii: "|")),
        0x2B: (UInt8(ascii: ","), UInt8(ascii: "<")),
        0x2F: (UInt8(ascii: "."), UInt8(ascii: ">")),
        0x2C: (UInt8(ascii: "/"), UInt8(ascii: "?")),
        0x32: (UInt8(ascii: "`"), UInt8(ascii: "~"))
    ]

    private static let functionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]

    public static func isShiftKeyCode(_ keyCode: UInt16) -> Bool {
        return keyCode == vkLeftShift || keyCode == vkRightShift
    }

    public static func isPureModifierKeyCode(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case vkLeftShift, vkRightShift, vkCapsLock, vkLeftControl, vkRightControl,
             vkLeftOption, vkRightOption, vkLeftCommand, vkRightCommand, 63 /* Fn */:
            return true
        default:
            return false
        }
    }

    public static func isNumpadKeyCode(_ keyCode: UInt16) -> Bool {
        return numpadAsciiMap[keyCode] != nil
    }

    public static func isFunctionKeyCode(_ keyCode: UInt16) -> Bool {
        return functionKeyCodes.contains(keyCode)
    }

    public static func isNavigationOrEditKeyCode(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case vkTab, vkReturn, vkKeypadEnter, vkBackspace, vkEscape, vkForwardDelete,
             vkHome, vkEnd, vkLeft, vkRight, vkUp, vkDown, vkPageUp, vkPageDown:
            return true
        default:
            return false
        }
    }

    /// Deterministic US-ANSI printable ASCII translation matching Windows `PrintableAsciiFromVirtualKey`.
    public static func printableAsciiFromKeyCode(
        _ keyCode: UInt16,
        shiftDown: Bool,
        capsLockOn: Bool
    ) -> UInt8? {
        if let lower = ansiLetterMap[keyCode] {
            let upper = shiftDown != capsLockOn
            return upper ? (lower - 32) : lower
        }
        if let pair = ansiSymbolMap[keyCode] {
            return shiftDown ? pair.1 : pair.0
        }
        if let num = numpadAsciiMap[keyCode] {
            return num
        }
        return nil
    }

    /// Uppercase ASCII letter (`A`..`Z`) for shortcut key matching regardless of Option/Control dead-key output.
    public static func uppercaseAsciiLetter(for keyCode: UInt16) -> UInt8? {
        guard let lower = ansiLetterMap[keyCode] else { return nil }
        return lower - 32
    }

    /// Translates a `MacKeyInput` into `(ovKeyCode, ovModifiers, printableAscii)`.
    public static func translateToOVKey(
        input: MacKeyInput,
        capsLockAlphanumeric: Bool
    ) -> (ovKeyCode: UInt32, ovModifiers: UInt32, printableAscii: UInt8?)? {
        let flags = input.modifierFlags
        let shiftDown = flags.contains(.shift)
        let ctrlDown = flags.contains(.control)
        let optDown = flags.contains(.option)
        let capsLockOn = flags.contains(.capsLock)

        var ovMods: UInt32 = 0
        if shiftDown { ovMods |= UInt32(KK_MOD_SHIFT) }
        if ctrlDown { ovMods |= UInt32(KK_MOD_CTRL) }
        if optDown { ovMods |= UInt32(KK_MOD_ALT_OPT) }
        if capsLockOn && !capsLockAlphanumeric { ovMods |= UInt32(KK_MOD_CAPSLOCK) }

        if let numAscii = numpadAsciiMap[input.keyCode] {
            ovMods |= UInt32(KK_MOD_NUMLOCK)
            return (UInt32(numAscii), ovMods, numAscii)
        }

        switch input.keyCode {
        case vkSpace:
            return (UInt32(KK_KEY_SPACE), ovMods, nil)
        case vkReturn, vkKeypadEnter:
            return (UInt32(KK_KEY_RETURN), ovMods, nil)
        case vkBackspace:
            return (UInt32(KK_KEY_BACKSPACE), ovMods, nil)
        case vkEscape:
            return (UInt32(KK_KEY_ESC), ovMods, nil)
        case vkTab:
            return (UInt32(KK_KEY_TAB), ovMods, nil)
        case vkForwardDelete:
            return (UInt32(KK_KEY_DELETE), ovMods, nil)
        case vkHome:
            return (UInt32(KK_KEY_HOME), ovMods, nil)
        case vkEnd:
            return (UInt32(KK_KEY_END), ovMods, nil)
        case vkLeft:
            return (UInt32(KK_KEY_LEFT), ovMods, nil)
        case vkRight:
            return (UInt32(KK_KEY_RIGHT), ovMods, nil)
        case vkUp:
            return (UInt32(KK_KEY_UP), ovMods, nil)
        case vkDown:
            return (UInt32(KK_KEY_DOWN), ovMods, nil)
        case vkPageUp:
            return (UInt32(KK_KEY_PAGE_UP), ovMods, nil)
        case vkPageDown:
            return (UInt32(KK_KEY_PAGE_DOWN), ovMods, nil)
        default:
            break
        }

        // When Ctrl or Option is held, macOS transforms `event.characters` into control codes
        // or Option dead-key diacritics (`∑`/`ß`/`≤`). Always derive exact ASCII from US-ANSI keyCode!
        if ctrlDown || optDown {
            if let ascii = printableAsciiFromKeyCode(input.keyCode, shiftDown: shiftDown, capsLockOn: capsLockOn) {
                return (UInt32(ascii), ovMods, ascii)
            }
            return nil
        }

        // Unmodified / Shift-only printable ASCII: respect `characters` if single printable ASCII
        // (preserving shifted punctuation contract: `,` vs `Shift+,` -> `<`), else fallback to ANSI map.
        if input.characters.utf8.count == 1, let byte = input.characters.utf8.first, byte >= 0x21 && byte <= 0x7E {
            return (UInt32(byte), ovMods, byte)
        }
        if let ascii = printableAsciiFromKeyCode(input.keyCode, shiftDown: shiftDown, capsLockOn: capsLockOn) {
            return (UInt32(ascii), ovMods, ascii)
        }
        return nil
    }

    public static func toFullWidthAscii(_ asciiByte: UInt8) -> String {
        if asciiByte == 0x20 {
            return "\u{3000}"
        }
        if asciiByte >= 0x21 && asciiByte <= 0x7E {
            let scalar = UnicodeScalar(0xFF00 + Int(asciiByte - 0x20))!
            return String(scalar)
        }
        return String(UnicodeScalar(asciiByte))
    }

    public static func convertAsciiToFullWidth(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if scalar.value == 0x20 {
                out.append("\u{3000}")
            } else if scalar.value >= 0x21 && scalar.value <= 0x7E {
                out.append(Character(UnicodeScalar(0xFF00 + (scalar.value - 0x20))!))
            } else {
                out.append(Character(scalar))
            }
        }
        return out
    }
}
