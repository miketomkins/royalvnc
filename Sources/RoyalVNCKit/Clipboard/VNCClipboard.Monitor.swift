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

	/// Changes seen this soon after monitoring starts only move the baseline and are
	/// never reported. The pasteboard's change count can lag behind for a moment
	/// after the first read (seen on iOS: it jumped by several counts on the first
	/// tick with no copy in between), so a baseline taken at start alone would still
	/// send whatever was already on the clipboard.
	private let settleInterval: TimeInterval = 1.0
	private var settleDeadline: Date?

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
	@MainActor
	func resetBaseline() {
		lastChangeCount = clipboard.changeCount
		settleDeadline = Date().addingTimeInterval(settleInterval)
	}

	func startMonitoring() {
		stopMonitoring()

#if !canImport(FoundationEssentials)
		guard timer == nil else { // Already have a timer
			return
		}

		DispatchQueue.main.async { [weak self] in
			guard let self else { return }

			// Content that is already on the clipboard is never sent on connect: start
			// from the current change count and let it settle (see `settleInterval`).
			// Only changes made after that are reported.
			self.resetBaseline()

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
		settleDeadline = nil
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

		if let settleDeadline, Date() < settleDeadline { // Still settling: baseline only
			return
		}

		guard let text = clipboard.text else { // No text
			return
		}

		delegate.clipboardMonitor(self,
								  didChangeText: text)
	}
}
#endif
