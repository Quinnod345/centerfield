import Foundation
import CenterFieldCore

/// Serializes HAL discovery, device changes and teardown away from the main
/// thread. The HAL callbacks and mixer clock never wait for this queue.
final class AudioRack: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.centerfield.hardware", qos: .userInitiated)
    private var session: StudioSession?
    private var observation: DeviceObservation?

    func observe(_ inventory: Inventory, changed: @escaping @Sendable () -> Void) {
        queue.async {
            let observer = DeviceObservation(queue: self.queue, changed: changed)
            self.observation = observer
            observer.update(inventory)
        }
    }

    func start(_ field: Field, inventory: Inventory) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    self.session?.stop()
                    self.session = try StudioSession(field, inventory: inventory)
                    continuation.resume()
                } catch {
                    self.session = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func set(_ field: Field, inventory: Inventory?, listening: ListenPoint?,
             onError: @escaping @MainActor @Sendable (String) -> Void) {
        queue.async {
            guard let engine = self.session else { return }
            do {
                if let inventory { try engine.reconcile(field, inventory: inventory, listening: listening) }
                else { try engine.adjust(field, listening: listening) }
            } catch {
                engine.stop()
                self.session = nil
                Task { @MainActor in onError(error.localizedDescription) }
            }
        }
    }

    func poll(analyzing target: EQTarget? = nil) async throws -> (levels: Levels, recovered: Bool) {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let engine = self.session else {
                    continuation.resume(throwing: FieldError("Check your outputs and start audio again."))
                    return
                }
                do {
                    let recovered = try engine.recoverPublisherIfNeeded()
                    continuation.resume(returning: (engine.levels(analyzing: target), recovered))
                } catch {
                    engine.stop()
                    self.session = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func connectReceiver(_ receiver: AirPlayReceiver) async throws -> [UInt32] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try AirPlay.request(receiver) }) }
        }
    }

    func discover() async throws -> Inventory {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result {
                    let current = try Inventory.read()
                    self.observation?.update(current)
                    return current
                })
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.session?.stop()
                self.session = nil
                continuation.resume()
            }
        }
    }

    func shutdown() {
        let done = DispatchSemaphore(value: 0)
        queue.async {
            self.observation = nil
            self.session?.stop()
            self.session = nil
            done.signal()
        }
        // HAL may be waiting on an OS permission dialog. Never trap Quit there.
        _ = done.wait(timeout: .now() + 2)
    }
}
