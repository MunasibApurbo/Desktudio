import AppKit
import ApplicationServices

/// Inspect only the focused browser window. No URLs, titles, or page text are needed.
enum DS21BrowserMedia {
    static func isVisiblePlayer(role: String, subrole: String, frame: CGRect, viewport: CGRect) -> Bool {
        let video = role == "AXVideo" || subrole == "AXVideo"
        let audio = role == "AXAudio" || subrole == "AXAudio"
        let visible = viewport.intersection(frame)
        return !visible.isNull && ((video && visible.width >= 96 && visible.height >= 54)
            || (audio && visible.width >= 64 && visible.height >= 16))
    }

    private static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func frame(_ node: AXUIElement) -> CGRect? {
        guard let pos = attribute(node, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
              let size = attribute(node, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &rect.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
        return rect
    }

    static func visible(in pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        guard let focused = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let window = focused as! AXUIElement
        guard let bounds = frame(window) else { return false }

        // Walk only visible branches and clip children to their web area's viewport.
        // Bound the work even on long, virtualized feeds.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.16
        var stack = [(window, bounds)]
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute,
                     kAXSizeAttribute, kAXVisibleChildrenAttribute, kAXChildrenAttribute] as CFArray
        while let (node, viewport) = stack.popLast(), ProcessInfo.processInfo.systemUptime < deadline {
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node, names, [], &result) == .success,
                  let values = result as? [AnyObject], values.count == 6 else { continue }
            let role = values[0] as? String ?? ""
            let subrole = values[1] as? String ?? ""
            var clip = viewport
            if CFGetTypeID(values[2]) == AXValueGetTypeID(), CFGetTypeID(values[3]) == AXValueGetTypeID() {
                var rect = CGRect.zero
                if AXValueGetValue(values[2] as! AXValue, .cgPoint, &rect.origin),
                   AXValueGetValue(values[3] as! AXValue, .cgSize, &rect.size), !rect.isEmpty {
                    if !rect.intersects(viewport) { continue }
                    if isVisiblePlayer(role: role, subrole: subrole, frame: rect, viewport: viewport) { return true }
                    if role == "AXWebArea" || role == "AXScrollArea" { clip = viewport.intersection(rect) }
                }
            }
            if role == "AXToolbar" || role == "AXTabGroup" || role == "AXMenuBar" { continue }
            let children = (values[4] as? [AXUIElement]) ?? (values[5] as? [AXUIElement]) ?? []
            for child in children.prefix(300).reversed() { stack.append((child, clip)) }
        }
        return false
    }
}
