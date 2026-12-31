import Combine
import SwiftUI

/// The app's own `@AppStorage`: a view is rebuilt when its setting changes, and only then.
///
/// SwiftUI's follows a key by key-value observing, which cannot follow a name with a dot in it ("phone.hue"): for
/// those it falls back to «some default was written», and every write of any default rebuilt every view with such a
/// setting, on all the tabs at once: Home, Search and the pager with each saved position, song and return (the
/// hitches of 1418, found by BodyChangesTests). A module's own name wins over an imported one, so all the
/// `@AppStorage("phone.…")` in the app are this.
@propertyWrapper
struct AppStorage<Value: SettingValue>: DynamicProperty {
    @ObservedObject private var box: SettingBox
    private let fallback: Value

    init(wrappedValue: Value, _ key: String) {
        fallback = wrappedValue
        box = SettingBox.of(key)
    }

    var wrappedValue: Value {
        get { box.object.flatMap(Value.init(setting:)) ?? fallback }
        nonmutating set {
            UserDefaults.standard.set(newValue.setting, forKey: box.key)
            box.refresh()
        }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

/// One key's value, shared by all the views that read it.
final class SettingBox: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    let key: String
    /// Written on the main thread only.
    private var known: NSObject?

    private init(_ key: String) {
        self.key = key
        known = Self.read(key)
    }

    /// Off the main thread the store itself is asked.
    var object: NSObject? { Thread.isMainThread ? known : Self.read(key) }

    private static func read(_ key: String) -> NSObject? { UserDefaults.standard.object(forKey: key) as? NSObject }

    /// On the main thread. Tells the views only of a value that is another one.
    func refresh() {
        guard Thread.isMainThread else { return DispatchQueue.main.async { self.refresh() } }
        let now = Self.read(key)
        guard now != known else { return }
        objectWillChange.send()
        known = now
    }

    // MARK: all of them

    private static let lock = NSLock()
    private static var boxes: [String: SettingBox] = [:]
    /// A write on the main thread is told at once, so that `withAnimation` around it still animates. One from
    /// another thread never waits for the main one: the writer may hold a lock the main thread wants.
    private static let watch: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            if Thread.isMainThread { refreshAll() } else { DispatchQueue.main.async { refreshAll() } }
        }

    static func of(_ key: String) -> SettingBox {
        _ = watch
        lock.lock()
        let found = boxes[key]
        lock.unlock()
        if let found { return found }
        // The defaults are never read under the lock.
        let made = SettingBox(key)
        lock.lock()
        defer { lock.unlock() }
        if let found = boxes[key] { return found }
        boxes[key] = made
        return made
    }

    private static func refreshAll() {
        lock.lock()
        let all = Array(boxes.values)
        lock.unlock()
        for box in all { box.refresh() }
    }
}

/// What a setting can be. A launch argument (`-phone.snow NO`) comes as text, so text is read as a number too.
protocol SettingValue {
    init?(setting: NSObject)
    var setting: Any { get }
}

extension Bool: SettingValue {
    init?(setting: NSObject) {
        if let number = setting as? NSNumber { self = number.boolValue }
        else if let text = setting as? NSString { self = text.boolValue }
        else { return nil }
    }
    var setting: Any { self }
}

extension Int: SettingValue {
    init?(setting: NSObject) {
        if let number = setting as? NSNumber { self = number.intValue }
        else if let text = setting as? NSString { self = text.integerValue }
        else { return nil }
    }
    var setting: Any { self }
}

extension Double: SettingValue {
    init?(setting: NSObject) {
        if let number = setting as? NSNumber { self = number.doubleValue }
        else if let text = setting as? NSString { self = text.doubleValue }
        else { return nil }
    }
    var setting: Any { self }
}

extension String: SettingValue {
    init?(setting: NSObject) {
        if let text = setting as? NSString { self = text as String }
        else if let number = setting as? NSNumber { self = number.stringValue }
        else { return nil }
    }
    var setting: Any { self }
}

extension PlaylistOrder: SettingValue {
    init?(setting: NSObject) {
        guard let text = setting as? NSString else { return nil }
        self.init(rawValue: text as String)
    }
    var setting: Any { rawValue }
}
