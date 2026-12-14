/// Owned exclusively by ClientMessageQueue's lock. Selection, receive-loop
/// callbacks and resize must agree on both the request area and the send order.
struct FramebufferRequests {
	enum Event {
		case select(VNCRegion?)
		case resize(VNCSize)
		case updated
		case endContinuousUpdates
	}

	private enum Continuous { case unknown, available, enabled, stopped }
	private var continuous = Continuous.unknown
	private var desktop: VNCRegion
	private var region: VNCRegion
	private var encodings: [VNCEncodingType]
	private(set) var acceptsCopyRect = true

	init(size: VNCSize, encodings: [VNCEncodingType]) {
		desktop = VNCRegion(location: .zero, size: size)
		region = desktop
		self.encodings = encodings
	}

	func request(incremental: Bool) -> VNCProtocol.FramebufferUpdateRequest {
		.init(incremental: incremental, xPosition: region.x, yPosition: region.y,
			  width: region.width, height: region.height)
	}

	private func validated(_ candidate: VNCRegion?) -> VNCRegion {
		guard let candidate, candidate.width > 0, candidate.height > 0,
			  Int(candidate.x) + Int(candidate.width) <= Int(desktop.width),
			  Int(candidate.y) + Int(candidate.height) <= Int(desktop.height) else {
			return desktop
		}
		return candidate
	}

	mutating func handle(_ event: Event, pending: inout [VNCSendableMessage]) {
		switch event {
		case .select(let candidate):
			let next = validated(candidate)
			guard next != region else { return }
			region = next

			// Unsubscribed pixels are no longer valid sources. Keep CopyRect
			// disabled even after reset, since RFB has no snapshot completion ID.
			if acceptsCopyRect {
				acceptsCopyRect = false
				encodings.removeAll { $0 == VNCFrameEncodingType.copyRect.rawValue }
				pending.append(VNCProtocol.SetEncodings(encodingTypes: encodings))
			}
		case .resize(let size):
			desktop = VNCRegion(location: .zero, size: size)
			region = desktop
		case .updated:
			guard continuous != .enabled,
				  !pending.contains(where: { $0 is VNCProtocol.FramebufferUpdateRequest }) else { return }
			pending.append(request(incremental: true))
			return
		case .endContinuousUpdates:
			switch continuous {
			case .unknown:
				continuous = .available
				// Keep the existing polling behavior until a region is selected.
				guard region != desktop else { return }
			case .enabled:
				// The server ended streaming. Fall back to requests without
				// repeatedly trying to re-enable an unsupported subscription.
				continuous = .stopped
			case .available, .stopped:
				return
			}
		}

		// Coalesce unsent subscriptions and polls, preserving unrelated input
		// and the SetEncodings barrier ahead of the first partial request.
		pending.removeAll {
			$0 is VNCProtocol.FramebufferUpdateRequest || $0 is VNCProtocol.EnableContinuousUpdates
		}
		if continuous == .enabled || (continuous == .available && region != desktop) {
			continuous = .enabled
			pending.append(VNCProtocol.EnableContinuousUpdates(enable: true,
				xPosition: region.x, yPosition: region.y, width: region.width, height: region.height))
		}
		// An incremental request (or changing a subscription alone) can leave
		// a static display blank. Explicit snapshots work in both RFB modes.
		pending.append(request(incremental: false))
	}
}
