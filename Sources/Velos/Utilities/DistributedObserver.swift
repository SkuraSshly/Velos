import Foundation

/// 收分布式通知（立即送达）。用 selector 形式注册，才能指定 .deliverImmediately
final class DistributedObserver: NSObject {
    private let handler: @MainActor (Notification) -> Void
    private let name: Notification.Name

    init(_ name: Notification.Name, handler: @escaping @MainActor (Notification) -> Void) {
        self.name = name
        self.handler = handler
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive(_:)), name: name,
                                                            object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func receive(_ notification: Notification) {
        let handler = self.handler
        if Thread.isMainThread {
            MainActor.assumeIsolated { handler(notification) }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { handler(notification) } }
        }
    }

    func invalidate() {
        DistributedNotificationCenter.default().removeObserver(self, name: name, object: nil)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }
}
