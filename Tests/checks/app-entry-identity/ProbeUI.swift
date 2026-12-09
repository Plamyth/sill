@_exported import Foundation

public enum EntryProbe {
    public static var secondary = 0
    public static var content = 0
    public static var workspace = 0
    public static var errors: [String] = []
}

public protocol View {}
public struct ProbeView: View {}
@resultBuilder public enum ViewBuilder {
    public static func buildBlock<V: View>(_ value: V) -> ProbeView { ProbeView() }
    public static func buildBlock() -> ProbeView { ProbeView() }
    public static func buildEither(first: ProbeView) -> ProbeView { ProbeView() }
    public static func buildEither(second: ProbeView) -> ProbeView { ProbeView() }
    public static func buildOptional(_ value: ProbeView?) -> ProbeView { ProbeView() }
}
public protocol Scene {}
public struct WindowGroup<V: View>: Scene {
    public init(@ViewBuilder content: () -> V) { _ = content() }
    public init<D: Codable & Hashable>(_ title: String, id: String, for type: D.Type,
        @ViewBuilder content: (Binding<D?>) -> V, defaultValue: () -> D) {
        let name = ProcessInfo.processInfo.environment["ENTRY_SCENE"] ?? "primary"
        let value = (try? JSONDecoder().decode(D.self, from: Data(("\"" + name + "\"").utf8))) ?? defaultValue()
        _ = content(Binding(wrappedValue: value))
    }
}
public protocol App {
    associatedtype Body: Scene
    init()
    var body: Body { get }
}
public extension App {
    static func main() {
        _ = Self().body
        let expected = ProcessInfo.processInfo.environment["ENTRY_EXPECTED"]!
        let actual = EntryProbe.secondary == 1 ? "secondary" : EntryProbe.content == 1 ? "normal" : EntryProbe.workspace == 1 ? "isolated" : "blocked"
        precondition(actual == expected, "expected \(expected), got \(actual)")
        precondition(EntryProbe.content + EntryProbe.workspace + EntryProbe.secondary <= 1, "multiple entry paths")
        let receiptError = ProcessInfo.processInfo.environment["ENTRY_RECEIPT_ERROR"] == "1"
        precondition(EntryProbe.errors.contains("canvasTestRuntimeReceiptError") == receiptError,
                     "unexpected receipt result")
        if actual == "blocked" {
            precondition(EntryProbe.errors.contains("sillAppIdentityError") ||
                         EntryProbe.errors.contains("canvasTestRuntimeError"), "missing error")
        }
        print("PASS entry=\(actual) content=\(EntryProbe.content) workspace=\(EntryProbe.workspace) errors=\(EntryProbe.errors)")
    }
}
@propertyWrapper public final class State<Value> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
@propertyWrapper public struct UIApplicationDelegateAdaptor<Value> {
    public var wrappedValue: Value { fatalError("delegate is not accessed in this boundary probe") }
    public init(_ type: Value.Type) {}
}
public struct Text: View {
    public init(_ value: String) {}
}
public enum Alignment { case top }
public extension View {
    func padding() -> Self { self }
    func accessibilityIdentifier(_ value: String) -> Self {
        EntryProbe.errors.append(value)
        return self
    }
    func onAppear(_ action: () -> Void) -> Self { action(); return self }
    func overlay<V: View>(alignment: Alignment, @ViewBuilder content: () -> V) -> Self {
        _ = content()
        return self
    }
}

@propertyWrapper public struct Binding<Value> {
    public var wrappedValue: Value
    public var projectedValue: Self { self }
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(projectedValue: Self) { self = projectedValue }
}
@propertyWrapper public final class StateObject<Value> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
