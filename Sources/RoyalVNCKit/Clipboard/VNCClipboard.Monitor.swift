#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

import Dispatch

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

final class VNCClipboardMonitor {
	let clipboard: VNCClipboard
	let monitoringInterval: TimeInterval
	let tolerance: TimeInterval

	weak var delegate: VNCClipboardMonitorDelegate?

	private(set) var isMonitoring = false

#if !canImport(FoundationEssentials)
	private var timer: Timer?
#endif

	private var lastChangeCount = 0

	init(clipboard: VNCClipboard,
		 monitoringInterval: TimeInterval,
		 tolerance: TimeInterval) {
		self.clipboard = clipboard
		self.monitoringInterval = monitoringInterval
		self.tolerance = tolerance
	}

	deinit {
		delegate = nil

		stopMonitoring()
	}
}

extension VNCClipboardMonitor {
	func startMonitoring() {
		stopMonitoring()

#if !canImport(FoundationEssentials)
		guard timer == nil else { // Already have a timer
			return
		}

		DispatchQueue.main.async { [weak self] in
			guard let self else { return }

			// Start from the current change count so content that is already on the
			// clipboard is never sent on connect; only changes made after monitoring
			// starts are reported. Read it on the main thread, where the timer reads it
			// too: off the main thread the pasteboard can report a stale count.
			self.lastChangeCount = self.clipboard.changeCount

            let timer = Timer.scheduledTimer(withTimeInterval: self.monitoringInterval,
                                             repeats: true,
                                             block: timerDidFire(_:))

			timer.tolerance = self.tolerance

            self.timer = timer
            self.isMonitoring = true
		}
#endif
	}

	func stopMonitoring() {
#if !canImport(FoundationEssentials)
		timer?.invalidate()
		timer = nil
#endif

		lastChangeCount = 0
		isMonitoring = false
	}
}

#if !canImport(FoundationEssentials)
private extension VNCClipboardMonitor {
	func timerDidFire(_ timer: Timer) {
		guard let delegate,
			  timer == self.timer else {
			return
		}

		guard delegate.clipboardMonitorShouldMonitor(self) else { // Should not monitor
			return
		}

		let currentChangeCount = clipboard.changeCount

		guard currentChangeCount != lastChangeCount else { // No changes
			return
		}

		lastChangeCount = currentChangeCount

		guard let text = clipboard.text else { // No text
			return
		}

		delegate.clipboardMonitor(self,
								  didChangeText: text)
	}
}
#endif
