import Foundation

/// Logs objects that should have been freed but are still alive a while later (a web view of a
/// closed or discarded tab kept by a cycle). Costs one weak reference and one timer per object.
enum LeakWatch {
    /// Objects still alive past the delay, for tests. Main thread only.
    private(set) static var leaks: [String] = []

    static func watch(_ object: AnyObject?, what: String, after delay: TimeInterval = 10,
                      report: @escaping (String) -> Void = { Log.write("leak: \($0) still alive") }) {
        guard let object else { return }
        weak var ref = object
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard ref != nil else { return }
            leaks.append(what)
            report(what)
        }
    }
}
