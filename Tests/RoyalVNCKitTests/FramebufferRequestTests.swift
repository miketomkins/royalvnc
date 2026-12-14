import XCTest
@testable import RoyalVNCKit

final class FramebufferRequestTests: XCTestCase {
	private let desktop = VNCRegion(x: 0, y: 0, width: 7680, height: 2160)
	private let left = VNCRegion(x: 0, y: 0, width: 3840, height: 2160)
	private let right = VNCRegion(x: 3840, y: 0, width: 3840, height: 2160)

	private func makeQueue() -> ClientMessageQueue {
		let queue = ClientMessageQueue()
		let first = queue.startFramebuffer(size: desktop.size, encodings: [1, 7, 0, -313, -308])
		XCTAssertEqual(Array(first.data), [3, 0, 0, 0, 0, 0, 30, 0, 8, 112])
		XCTAssertTrue(queue.acceptsCopyRect)
		return queue
	}

	private func assertSnapshot(_ queue: ClientMessageQueue, _ expected: VNCRegion,
								incremental: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws {
		let message = try XCTUnwrap(queue.dequeue() as? VNCProtocol.FramebufferUpdateRequest, file: file, line: line)
		XCTAssertEqual(message.incremental, incremental, file: file, line: line)
		XCTAssertEqual(VNCRegion(x: message.xPosition, y: message.yPosition,
								 width: message.width, height: message.height), expected, file: file, line: line)
	}

	private func assertStream(_ queue: ClientMessageQueue, _ expected: VNCRegion,
							  file: StaticString = #filePath, line: UInt = #line) throws {
		let message = try XCTUnwrap(queue.dequeue() as? VNCProtocol.EnableContinuousUpdates, file: file, line: line)
		XCTAssertTrue(message.enable, file: file, line: line)
		XCTAssertEqual(VNCRegion(x: message.xPosition, y: message.yPosition,
								 width: message.width, height: message.height), expected, file: file, line: line)
		try assertSnapshot(queue, expected, file: file, line: line)
		XCTAssertNil(queue.dequeue(), file: file, line: line)
	}

	func testIncrementalSelectionSwitchAndReset() throws {
		let queue = makeQueue()
		queue.framebufferEvent(.updated)
		try assertSnapshot(queue, desktop, incremental: true)
		queue.framebufferEvent(.select(right))
		let encodings = try XCTUnwrap(queue.dequeue() as? VNCProtocol.SetEncodings)
		XCTAssertEqual(encodings.encodingTypes, [7, 0, -313, -308])
		XCTAssertFalse(queue.acceptsCopyRect)
		XCTAssertEqual(Array(try XCTUnwrap(queue.dequeue()).data), [3, 0, 15, 0, 0, 0, 15, 0, 8, 112])
		queue.framebufferEvent(.updated)
		try assertSnapshot(queue, right, incremental: true)
		queue.framebufferEvent(.select(right))
		XCTAssertNil(queue.dequeue())
		queue.framebufferEvent(.select(left))
		try assertSnapshot(queue, left)
		queue.framebufferEvent(.select(nil))
		try assertSnapshot(queue, desktop)
		XCTAssertFalse(queue.acceptsCopyRect)
		queue.framebufferEvent(.updated)
		try assertSnapshot(queue, desktop, incremental: true)
	}

	func testContinuousSelectionAndResizeRetargetTheSubscription() throws {
		let queue = makeQueue()
		queue.framebufferEvent(.endContinuousUpdates)
		queue.framebufferEvent(.updated)
		try assertSnapshot(queue, desktop, incremental: true)
		queue.framebufferEvent(.select(right))
		XCTAssertTrue(queue.dequeue() is VNCProtocol.SetEncodings)
		try assertStream(queue, right)
		queue.framebufferEvent(.updated)
		XCTAssertNil(queue.dequeue())
		queue.framebufferEvent(.select(left))
		try assertStream(queue, left)
		queue.framebufferEvent(.select(nil))
		try assertStream(queue, desktop)
		queue.framebufferEvent(.select(right))
		try assertStream(queue, right)
		let resized = VNCRegion(x: 0, y: 0, width: 1024, height: 768)
		queue.framebufferEvent(.resize(resized.size))
		try assertStream(queue, resized)
		queue.framebufferEvent(.select(right))
		XCTAssertNil(queue.dequeue())
	}

	func testLateContinuousSupportAndServerFallbackKeepSelectedBounds() throws {
		let queue = makeQueue()
		queue.framebufferEvent(.select(left))
		XCTAssertTrue(queue.dequeue() is VNCProtocol.SetEncodings)
		try assertSnapshot(queue, left)
		queue.framebufferEvent(.endContinuousUpdates)
		try assertStream(queue, left)
		queue.framebufferEvent(.endContinuousUpdates)
		try assertSnapshot(queue, left)
		queue.framebufferEvent(.updated)
		try assertSnapshot(queue, left, incremental: true)
		queue.framebufferEvent(.select(right))
		try assertSnapshot(queue, right)
		XCTAssertNil(queue.dequeue())
	}

	func testZeroOverflowAndOutOfBoundsFallBackToFull() throws {
		let queue = makeQueue()
		for invalid in [
			VNCRegion.zero,
			VNCRegion(x: 0, y: 1, width: 10, height: 0),
			VNCRegion(x: .max, y: 0, width: .max, height: 10),
			VNCRegion(x: 0, y: .max, width: 1, height: 1),
			VNCRegion(x: 3841, y: 0, width: 3840, height: 1),
			VNCRegion(x: 1, y: 2160, width: 1, height: 1)
		] {
			let initial = queue.acceptsCopyRect
			queue.framebufferEvent(.select(right))
			if initial { XCTAssertTrue(queue.dequeue() is VNCProtocol.SetEncodings) }
			try assertSnapshot(queue, right)
			queue.framebufferEvent(.select(invalid))
			try assertSnapshot(queue, desktop)
			XCTAssertNil(queue.dequeue())
		}
	}

	func testRapidSwitchRetiresPendingRequestsWithoutDroppingInput() throws {
		let queue = makeQueue()
		queue.framebufferEvent(.updated)
		queue.framebufferEvent(.select(left))
		queue.enqueue(VNCProtocol.KeyEvent(isDown: false, key: 1))
		queue.framebufferEvent(.select(right))
		queue.framebufferEvent(.updated)
		XCTAssertTrue(queue.dequeue() is VNCProtocol.SetEncodings)
		XCTAssertTrue(queue.dequeue() is VNCProtocol.KeyEvent)
		try assertSnapshot(queue, right)
		XCTAssertNil(queue.dequeue())
		queue.framebufferEvent(.updated)
		queue.framebufferEvent(.resize(left.size))
		try assertSnapshot(queue, left)
		queue.framebufferEvent(.updated)
		try assertSnapshot(queue, left, incremental: true)
		queue.finish()
		queue.framebufferEvent(.select(right))
		XCTAssertNil(queue.dequeue())
	}

	func testWithdrawnCopyRectConsumesTheSourceWithoutReusingItsPixels() async throws {
		let queue = makeQueue()
		let logger = VNCPrintLogger()
		let surface = try VNCFramebuffer(logger: logger, size: VNCSize(width: 8, height: 8), screens: [],
			pixelFormat: .init(depth: 24), allocator: VNCFramebufferMallocAllocator())
		let rectangle = VNCProtocol.Rectangle(xPosition: 1, yPosition: 0, width: 1, height: 1, encodingType: 1)
		let decoder = VNCProtocol.CopyRectEncoding(shouldApply: { queue.acceptsCopyRect })
		let bytes = surface.surfaceAddress.assumingMemoryBound(to: UInt8.self)
		bytes[0] = 42
		let reader = CopyReader()
		try await decoder.decodeRectangle(rectangle, framebuffer: surface, connection: reader, logger: logger)
		XCTAssertEqual(bytes[4], 42)
		queue.framebufferEvent(.select(right))
		bytes[0] = 99
		try await decoder.decodeRectangle(rectangle, framebuffer: surface, connection: reader, logger: logger)
		XCTAssertEqual(bytes[4], 42)
		XCTAssertEqual(reader.consumed, 8)
	}

	func testWakeupsBufferBeforeTheWriterStartsAndFinishOnDisconnect() async {
		let queue = makeQueue()
		queue.framebufferEvent(.select(right))
		var iterator = queue.wakeups.stream.makeAsyncIterator()
		let woke: Void? = await iterator.next()
		XCTAssertNotNil(woke)
		queue.finish()
		let finished: Void? = await iterator.next()
		XCTAssertNil(finished)
	}
}

/// A synthetic CopyRect always points at source pixel (0, 0).
private final class CopyReader: NetworkConnectionReading {
	private(set) var consumed = 0

	func read(minimumLength: Int, maximumLength: Int) async throws -> Data {
		consumed += maximumLength
		return Data(repeating: 0, count: maximumLength)
	}
}
