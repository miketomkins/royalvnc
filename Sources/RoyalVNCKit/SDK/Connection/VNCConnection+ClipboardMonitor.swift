#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension VNCConnection {
	func startMonitoringClipboard() {
		guard settings.isClipboardRedirectionEnabled else { return }

		clipboardMonitor.startMonitoring()
	}

	func stopMonitoringClipboard() {
		guard settings.isClipboardRedirectionEnabled else { return }

		clipboardMonitor.stopMonitoring()
	}
}

// MARK: - VNCClipboardMonitorDelegate
extension VNCConnection: VNCClipboardMonitorDelegate {
	func clipboardMonitorShouldMonitor(_ clipboardMonitor: VNCClipboardMonitor) -> Bool {
		let isConnected = connectionState.status == .connected

		return isConnected && clientToServerMessageQueue.clipboardGeneration != nil
	}

	func clipboardMonitor(_ clipboardMonitor: VNCClipboardMonitor,
						  didChangeText text: String) {
		logger.logDebug("Clipboard Monitor did change text")

		guard settings.isClipboardRedirectionEnabled else { return }

		enqueueClientCutTextMessage(text)
	}
}

public extension VNCConnection {
	/// Pause both directions, including one-off sends. Resuming ignores content
	/// copied during the pause. Bytes already handed to the network cannot be recalled.
	@MainActor
	func setClipboardRedirectionPaused(_ paused: Bool) {
		guard paused != (clientToServerMessageQueue.clipboardGeneration == nil) else { return }
		if !paused && settings.isClipboardRedirectionEnabled {
			clipboardMonitor.resetBaseline()
		}
		clientToServerMessageQueue.setClipboardPaused(paused)
	}
}
