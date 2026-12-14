import Dispatch
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Queue Management
extension VNCConnection {
	func enqueueKeyEvent(key: VNCKeyCode,
						 isDown: Bool) {
		guard settings.inputMode != .none else { return }

		let isARD = state.isAppleRemoteDesktop
		let keyCode = key.rawValue(forAppleRemoteDesktop: isARD)

		let keyEvent = VNCProtocol.KeyEvent(isDown: isDown,
											key: keyCode)

		logger.logDebug("Enqueuing Key \(keyEvent.description)")

		enqueueClientToServerMessage(keyEvent)
	}

    func enqueueMouseEvent(nonNormalizedX: UInt16,
                           nonNormalizedY: UInt16) {
        guard settings.inputMode != .none else { return }

        let normalizedPosition = normalizedMousePosition(x: nonNormalizedX,
                                                         y: nonNormalizedY)

        enqueueMouseEvent(buttons: mouseButtonState,
                          position: normalizedPosition)
    }

    func enqueueMouseEvent(buttons: VNCProtocol.MousePointerButton,
                           nonNormalizedX: UInt16,
                           nonNormalizedY: UInt16) {
        guard settings.inputMode != .none else { return }

        let normalizedPosition = normalizedMousePosition(x: nonNormalizedX,
                                                         y: nonNormalizedY)

        enqueueMouseEvent(buttons: buttons,
                          position: normalizedPosition)
    }

	func enqueueMouseEvent(buttons: VNCProtocol.MousePointerButton,
						   position: VNCProtocol.MousePosition) {
		guard settings.inputMode != .none else { return }

		let pointerEvent = VNCProtocol.PointerEvent(buttons: buttons,
													position: position)

		enqueueClientToServerMessage(pointerEvent)
	}

	func enqueueClientCutTextMessage(_ text: String) {
		let clientCutTextMessage = VNCProtocol.ClientCutText(text: text)

		enqueueClientToServerMessage(clientCutTextMessage)
	}

	func enqueueClientToServerMessage(_ message: VNCSendableMessage) {
		clientToServerMessageQueue.enqueue(message)
	}

    func normalizedMousePosition(x: UInt16,
                                 y: UInt16) -> VNCProtocol.MousePosition {
        var normalizedX = x
        var normalizedY = y

        let framebufferWidth = framebuffer?.size.width ?? 0
        let framebufferHeight = framebuffer?.size.height ?? 0

        if normalizedY > framebufferHeight {
            normalizedY = framebufferHeight
        }

        if normalizedX > framebufferWidth {
            normalizedX = framebufferWidth
        }

        let normalizedPosition = VNCProtocol.MousePosition(x: normalizedX,
                                                           y: normalizedY)

        return normalizedPosition
    }
}

/// Serialize producers and the network writer. A pause discards pending clipboard
/// messages, including explicit sends, without losing key releases or pointer events.
final class ClientMessageQueue {
	private let lock = DispatchQueue(label: "com.royalapps.royalvnc.outbox")
	private var pending = [VNCSendableMessage]()
	let wakeups = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
	private var requests: FramebufferRequests?
	private var paused = false
	private var generation: UInt64 = 0

	var clipboardGeneration: UInt64? {
		lock.sync { paused ? nil : generation }
	}

	func setClipboardPaused(_ value: Bool) {
		lock.sync {
			guard paused != value else { return }
			paused = value
			generation &+= 1
			if value { pending.removeAll { $0 is VNCProtocol.ClientCutText } }
		}
	}

	func enqueue(_ message: VNCSendableMessage) {
		lock.sync {
			guard !paused || !(message is VNCProtocol.ClientCutText) else { return }
			pending.append(message)
			wakeups.continuation.yield(())
		}
	}

	func dequeue() -> VNCSendableMessage? {
		lock.sync { pending.isEmpty ? nil : pending.removeFirst() }
	}

	func startFramebuffer(size: VNCSize, encodings: [VNCEncodingType]) -> VNCProtocol.FramebufferUpdateRequest {
		lock.sync {
			pending.removeAll()
			let initial = FramebufferRequests(size: size, encodings: encodings)
			requests = initial
			return initial.request(incremental: false)
		}
	}

	func framebufferEvent(_ event: FramebufferRequests.Event) {
		lock.sync {
			requests?.handle(event, pending: &pending)
			if !pending.isEmpty { wakeups.continuation.yield(()) }
		}
	}

	var acceptsCopyRect: Bool {
		lock.sync { requests?.acceptsCopyRect == true }
	}

	func finish() {
		lock.sync {
			requests = nil
			pending.removeAll()
			wakeups.continuation.finish()
		}
	}
}
