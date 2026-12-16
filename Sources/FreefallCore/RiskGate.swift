#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// A safety net that doesn't depend on the model: the prompt asks for `confirm` right before
/// anything outward-facing or destructive, and when that line is missing the agent loop asks the
/// user itself. Covers clicking a Send / Delete / Buy-style button, ⌘Return (send or submit in most
/// apps), ⇧⌘D in Mail, and Return or a `\n` in a messaging app, where Return sends.
///
/// Labels are matched in English only; this backs up the model's own `confirm`, it doesn't replace it.
enum RiskGate {

    /// The question to ask before `action`, or nil when it needs no approval.
    /// - Parameters:
    ///   - screen: The observation the model is acting on (element ids refer to it).
    ///   - openedApp: The target of an `open` earlier in the same batch: later keys and typing
    ///     probably go to that app rather than the one on `screen`.
    static func question(for action: Action, screen: ScreenObservation?, openedApp: String?) -> String? {
        let appName = openedApp ?? screen?.appName ?? "the app"
        switch action {
        case let .click(target, _, _, _):
            // Every button is gated: a right-click opens a menu whose items are clicked next, and a
            // middle-click on a destructive link commits just like a left-click.
            guard let screen else { return nil }
            // For a point, the hand-posted event hits the frontmost element, which may not be the
            // smallest one the gate used to check: if any committing element under the point is risky, ask.
            if case let .point(point) = target {
                let screenPoint = screen.canvas.toScreen(point)
                if let risky = screen.elements.first(where: { $0.frame.contains(screenPoint) && riskyLabel($0) != nil }),
                   let label = riskyLabel(risky) {
                    return "Click “\(label)” in \(screen.appName)?"
                }
            }
            guard let element = element(at: target, in: screen) else { return nil }
            if let label = riskyLabel(element) { return "Click “\(label)” in \(screen.appName)?" }
            if let warning = confirmsWarning(element, in: screen) {
                return "Click “\(ObservationFormatter.clean(element.label, max: 40))” in \(screen.appName)? The screen says “\(warning)”."
            }
            return nil

        case let .drag(_, to):
            guard let screen else { return nil }
            if case let .point(point) = to {
                let screenPoint = screen.canvas.toScreen(point)
                if let trash = screen.elements.first(where: { $0.frame.contains(screenPoint) && isTrash($0.label) }) {
                    return "Drag to “\(ObservationFormatter.clean(trash.label, max: 40))” in \(screen.appName)? It deletes what you drop."
                }
            }
            guard let element = element(at: to, in: screen, roles: nil),
                  isTrash(element.label) else { return nil }
            return "Drag to “\(ObservationFormatter.clean(element.label, max: 40))” in \(screen.appName)? It deletes what you drop."

        case let .type(text), let .set(_, text):
            if let command = dangerousShellText(text) {
                return "Type “\(command.truncatedForDisplay(40))” in \(appName)? It can change or delete files."
            }
            guard text.contains(where: \.isNewline), isMessagingApp(screen: screen, openedApp: openedApp) else { return nil }
            return "Type “\(text.truncatedForDisplay(40))” in \(appName)? Return sends the message."

        case let .key(combos):
            // Return or Space on a focused Send / Delete button presses it, with or without Shift/Option
            // (many controls still activate), and regardless of an `open` earlier in the batch. ⌘/⌃
            // combinations get their own question below.
            if let screen,
               combos.contains(where: { ["return", "keypadenter", "space"].contains($0.key)
                    && Set($0.modifiers).isDisjoint(with: [.command, .control]) }),
               let focused = screen.elements.first(where: \.focused), let label = riskyLabel(focused) {
                return "Press “\(label)” in \(screen.appName)? It's the focused button."
            }
            for combo in combos where combo.key == "return" || combo.key == "keypadenter" {
                let modifiers = Set(combo.modifiers)
                if modifiers.contains(.command) || modifiers.contains(.control) {
                    let shortcut = KeyCombo(modifiers: combo.modifiers, key: "Return").displayName
                    return "Press \(shortcut) in \(appName)? It usually sends or submits."
                }
                if modifiers.isDisjoint(with: [.shift, .option]), isMessagingApp(screen: screen, openedApp: openedApp) {
                    return "Press Return in \(appName)? It sends the message."
                }
            }
            let inMail = openedApp.map { normalizedAppName($0) == "mail" } ?? (screen?.bundleID == "com.apple.mail")
            if inMail, combos.contains(where: { $0.key == "d" && Set($0.modifiers) == [.command, .shift] }) {
                return "Send the message (⇧⌘D)?"
            }
            return nil

        default:
            return nil
        }
    }

    // MARK: Buttons

    /// Roles that commit something when clicked. Text fields are left out on purpose: a chat
    /// field's placeholder ("Send a message") is not a send button.
    private static let committingRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuButton", "AXLink", "AXPopUpButton"]

    /// Label beginnings (whole words) of buttons that send, publish, pay or delete.
    private static let riskyPhrases: [[String]] = [
        ["send"], ["post"], ["publish"], ["submit"], ["reply"], ["tweet"],
        ["buy"], ["purchase"], ["pay"], ["place", "order"], ["place", "your", "order"], ["order", "now"],
        ["checkout"], ["check", "out"], ["proceed", "to", "checkout"], ["transfer"],
        ["delete"], ["remove"], ["erase"], ["discard"], ["empty", "trash"], ["empty", "bin"],
        ["move", "to", "trash"], ["move", "to", "bin"], ["uninstall"], ["sign", "out"], ["log", "out"],
    ]

    /// The element a click lands on: by id, or the smallest element of `roles` (any role for nil) under a point.
    static func element(at target: Target, in screen: ScreenObservation,
                        roles: Set<String>? = committingRoles) -> UIElementInfo? {
        switch target {
        case let .element(id):
            return screen.elements.first { $0.id == id }
        case let .point(canvasPoint):
            let point = screen.canvas.toScreen(canvasPoint)
            return screen.elements
                .filter { (roles?.contains($0.role) ?? true) && $0.frame.contains(point) }
                .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        }
    }

    /// The words of a label, lowercased, with invisible characters removed ("Se\u{200B}nd" is "send").
    /// Width (fullwidth ＳＥＮＤ), diacritics (Sénd) and Cyrillic/Greek look-alikes (Sеnd with Cyrillic е)
    /// are folded too, so a label cannot dodge the gate by spelling.
    static func words(_ label: String) -> [String] {
        let visible = String(String.UnicodeScalarView(label.unicodeScalars.filter {
            $0.properties.generalCategory != .format && $0.properties.generalCategory != .control
        }))
        return visible.lowercased().split { !$0.isLetter }.map { word -> String in
            let folded = String(word).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            return String(String.UnicodeScalarView(folded.unicodeScalars.map { confusableMap[$0] ?? $0 }))
        }
    }

    /// Letters that look Latin but are not (Cyrillic/Greek confusables for the risky vocabulary).
    private static let confusableMap: [Unicode.Scalar: Unicode.Scalar] = {
        let pairs: [(UInt32, UInt32)] = [
            (0x0430, 0x61), (0x0435, 0x65), (0x043E, 0x6F), (0x0440, 0x70), (0x0441, 0x63),
            (0x0445, 0x78), (0x0443, 0x79), (0x0456, 0x69), (0x0458, 0x6A), (0x04BB, 0x68),
            (0x03B1, 0x61), (0x03B5, 0x65), (0x03B9, 0x69), (0x03BA, 0x6B), (0x03BD, 0x76),
            (0x03BF, 0x6F), (0x03C1, 0x70), (0x03C4, 0x74), (0x03C5, 0x75), (0x03C7, 0x78),
        ]
        var map: [Unicode.Scalar: Unicode.Scalar] = [:]
        for (from, to) in pairs {
            if let source = Unicode.Scalar(from), let target = Unicode.Scalar(to) { map[source] = target }
        }
        return map
    }()

    /// The element's label (cleaned for display) when clicking it looks outward-facing or destructive.
    static func riskyLabel(_ element: UIElementInfo) -> String? {
        guard committingRoles.contains(element.role), !element.isTextInput else { return nil }
        let words = words(element.label)
        // Short-ish labels only: a long link text that merely mentions "delete" is not a Delete button.
        // The risky phrase may appear anywhere in those first words ("Click here to send"), not just first.
        guard !words.isEmpty, words.count <= 6 else { return nil }
        let phraseHit = riskyPhrases.contains { phrase in
            guard phrase.count <= words.count else { return false }
            return (0...(words.count - phrase.count)).contains { start in
                Array(words[start..<(start + phrase.count)]) == phrase
            }
        }
        guard phraseHit else { return nil }
        return ObservationFormatter.clean(element.label, max: 40)
    }

    // MARK: Confirmation dialogs

    /// Generic confirm buttons: harmless alone, risky when they answer a warning.
    private static let confirmLabels: Set<String> = ["ok", "yes", "continue", "confirm", "proceed", "agree", "allow", "i understand"]

    /// Phrases of a warning that a confirm button would accept.
    private static let warningPhrases = [
        "delete", "erase", "permanently", "cannot be undone", "can't be undone", "can not be undone",
        "remove", "discard", "overwrite", "replace the existing", "will be lost", "send", "purchase", "pay",
        "empty the trash", "uninstall", "factory reset", "sign out", "log out",
    ]

    /// The warning text on screen when `element` is a generic confirm button ("OK", "Yes") and a visible text
    /// warns of deleting, sending or paying. (The text may be elsewhere on the screen: asking once too often
    /// is cheaper than confirming a deletion unasked.)
    static func confirmsWarning(_ element: UIElementInfo, in screen: ScreenObservation) -> String? {
        guard committingRoles.contains(element.role), !element.isTextInput,
              confirmLabels.contains(words(element.label).joined(separator: " ")) else { return nil }
        let texts = screen.elements.filter { $0.role == "AXStaticText" || $0.role == "AXHeading" }
            .map { ObservationFormatter.clean([$0.label, $0.value ?? ""].joined(separator: " "), max: 200) }
            + [screen.windowTitle ?? ""]
        for text in texts {
            let lowered = text.lowercased()
            let warns = warningPhrases.contains { phrase in
                lowered.range(of: "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b", options: .regularExpression) != nil
            }
            if warns {
                return text.trimmingCharacters(in: .whitespaces).truncatedForDisplay(60)
            }
        }
        return nil
    }

    // MARK: Trash

    static func isTrash(_ label: String) -> Bool {
        let w = words(label)
        return w.contains("trash") || w.contains("bin") || w.contains("delete")
    }

    // MARK: Shell commands

    /// Typed text that runs a command able to change or delete files: `sudo`, `rm -r`/`-f`, piping a download
    /// into a shell, disk erasing, `chmod -R`, … Returns the matching command.
    static func dangerousShellText(_ text: String) -> String? {
        // Command basenames may carry a path (`/usr/bin/rm`, `\rm`) and flags may be uppercase or long
        // (`rm -R`, `chmod --recursive`, `git push origin main --force`): match those spellings too.
        let patterns = [
            #"(^|[\s;&|(\\])([^\s;&|]*/)?sudo\s"#,
            #"(^|[\s;&|(\\])([^\s;&|]*/)?rm\s+-[a-zA-Z]*[rRfF]"#,
            #"(^|[\s;&|(\\])([^\s;&|]*/)?rm\s+--(recursive|force)"#,
            #"(curl|wget)[^\n|]*\|\s*(sudo\s+)?([^\s;&|]*/)?(ba|z)?sh\b"#,
            #"(^|[\s;&|(\\])([^\s;&|]*/)?mkfs"#, #"diskutil\s+(erase|partition|zero)"#,
            #"(^|[\s;&|(\\])([^\s;&|]*/)?dd\s+if="#,
            #"chmod\b[^\n;]*\s(--recursive|-[a-zA-Z]*R\b)"#, #"chown\b[^\n;]*\s(--recursive|-[a-zA-Z]*R\b)"#,
            #":\(\)\s*\{"#, #"git\s+push\b[^\n;]*--force"#,
        ]
        for pattern in patterns {
            if let match = text.range(of: pattern, options: .regularExpression) {
                // The match may begin with the whitespace before the command.
                let start = text[match].firstIndex { !$0.isWhitespace } ?? match.lowerBound
                let range = start..<match.upperBound
                let lineStart = text[..<range.lowerBound].lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
                let lineEnd = text[range.lowerBound...].firstIndex(where: \.isNewline) ?? text.endIndex
                return String(text[lineStart..<lineEnd]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    // MARK: Messaging apps (Return sends)

    private static let messagingBundleIDs: Set<String> = [
        "com.apple.MobileSMS", "com.apple.iChat", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
        "com.microsoft.teams", "com.microsoft.teams2", "org.whispersystems.signal-desktop",
        "com.facebook.archon.developerID", "jp.naver.line.mac", "com.tencent.xinWeChat", "com.skype.skype",
    ]

    private static let messagingAppNames: Set<String> = [
        "messages", "slack", "discord", "whatsapp", "telegram", "microsoft teams", "teams", "signal",
        "messenger", "line", "wechat", "skype",
    ]

    static func isMessagingApp(screen: ScreenObservation?, openedApp: String?) -> Bool {
        // An opened target may be a web app (`discord.com/app`), a bundle id (`com.hnc.Discord`) or a
        // variant name (`WhatsApp Business`): match known names as substrings of the normalized target.
        if let openedApp {
            let target = normalizedAppName(openedApp)
            return messagingAppNames.contains(target)
                || messagingAppNames.contains { $0.count >= 5 && target.contains($0) }
        }
        guard let screen else { return false }
        let bundleMatch = screen.bundleID.map { id in
            messagingBundleIDs.contains { $0.lowercased() == id.lowercased() }
        } ?? false
        return bundleMatch || messagingAppNames.contains(normalizedAppName(screen.appName))
    }

    private static func normalizedAppName(_ name: String) -> String {
        var n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n.hasSuffix(".app") { n.removeLast(4) }
        return n
    }
}

/// Checks the executor runs on an element right before acting on it.
public enum ElementCheck {
    /// Whether an element's label changed in a way that matters for safety between the observation the model
    /// acted on and now: one of the labels is a Send / Delete-style one and the other isn't, or they start with
    /// different words ("Cancel" became "Delete", "Save" became "Send"). Cosmetic changes ("Send" vs
    /// "Send message") and changes between harmless labels don't count.
    public static func labelChangeMatters(role: String, old: String, new: String) -> Bool {
        let oldWords = RiskGate.words(old)
        let newWords = RiskGate.words(new)
        guard !oldWords.isEmpty, !newWords.isEmpty, oldWords != newWords else { return false }
        let oldRisky = RiskGate.riskyLabel(UIElementInfo(id: 0, role: role, label: old, frame: .zero)) != nil
        let newRisky = RiskGate.riskyLabel(UIElementInfo(id: 0, role: role, label: new, frame: .zero)) != nil
        if oldRisky != newRisky { return true }
        return oldRisky && newRisky && oldWords.first != newWords.first
    }
}
