import Foundation

// One queue per store, including across rescans. A blocked syscall keeps its slot
// until it actually returns. Never start a second read for that URL meanwhile.
@MainActor
final class AppMetadataQueue {
    typealias Item = AppScanner.RawApp
    private var generation = UUID()
    private var pending: [Item] = []
    private var running = Set<URL>()
    private var remaining = 0
    private var deferred: [URL: Item] = [:]
    private var ready: [Item] = []
    private var flush: Task<Void, Never>?
    private var deliver: (([Item], Bool) -> Void)?

    func cancel() {
        generation = UUID()
        pending.removeAll()
        deferred.removeAll()
        ready.removeAll()
        deliver = nil
        flush?.cancel()
        flush = nil
    }

    func start(_ items: [Item], deliver: @escaping ([Item], Bool) -> Void) {
        cancel()
        self.deliver = deliver
        remaining = items.count
        pending = items.reversed()
        schedule()
    }

    private func schedule() {
        guard deliver != nil else { return }
        while running.count < 3, let item = pending.popLast() {
            guard running.insert(item.url).inserted else {
                deferred[item.url] = item
                continue
            }
            DispatchQueue.global(qos: .utility).async { [weak self, generation] in
                let result = autoreleasepool { AppScanner.localized(item) }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.running.remove(item.url)
                    if let retry = self.deferred.removeValue(forKey: item.url) { self.pending.append(retry) }
                    if generation == self.generation {
                        self.remaining -= 1
                        self.ready.append(result)
                    }
                    self.schedule()
                }
            }
        }
        if remaining == 0 {
            flush?.cancel()
            flush = nil
            publish(finished: true)
            deliver = nil
        } else if !ready.isEmpty && flush == nil {
            flush = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                self?.flush = nil
                self?.publish(finished: false)
            }
        }
    }

    private func publish(finished: Bool) {
        deliver?(ready, finished)
        ready.removeAll(keepingCapacity: true)
    }
}
