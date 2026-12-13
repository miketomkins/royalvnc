import XCTest
@testable import RoyalVNCKit

final class ConnectionPolicyTests: XCTestCase {
	func testAuthenticatedTypesAlwaysWin() throws {
		for allowed in [true, false] {
			XCTAssertEqual(try VNCConnection.preferredSecurityType([.none, .vnc, .diffieHellman], allowsUnauthenticated: allowed), .diffieHellman)
			XCTAssertEqual(try VNCConnection.preferredSecurityType([.none, .vnc], allowsUnauthenticated: allowed), .vnc)
			XCTAssertEqual(try VNCConnection.preferredSecurityType([.none, .ultraVNCMSLogonII], allowsUnauthenticated: allowed), .ultraVNCMSLogonII)
		}
	}

	func testRefusalAndExplicitException() throws {
		XCTAssertThrowsError(try VNCConnection.preferredSecurityType([.none], allowsUnauthenticated: false)) {
			guard case VNCError.authentication(.unauthenticatedConnectionRefused) = $0 else {
				return XCTFail("Unexpected error: \($0)")
			}
		}
		XCTAssertEqual(try VNCConnection.preferredSecurityType([.none], allowsUnauthenticated: true), .none)
		XCTAssertThrowsError(try VNCConnection.preferredSecurityType([.tight], allowsUnauthenticated: true))
	}

	func testLegacySelection() throws {
		XCTAssertThrowsError(try VNCConnection.legacySecurityType(1, allowsUnauthenticated: false))
		XCTAssertEqual(try VNCConnection.legacySecurityType(1, allowsUnauthenticated: true), .none)
		XCTAssertEqual(try VNCConnection.legacySecurityType(2, allowsUnauthenticated: false), .vnc)
		XCTAssertThrowsError(try VNCConnection.legacySecurityType(257, allowsUnauthenticated: true))
	}

	func testPauseDropsStaleClipboardMessagesOnly() throws {
		let queue = ClientMessageQueue()
		let before = try XCTUnwrap(queue.clipboardGeneration)
		queue.enqueue(VNCProtocol.ClientCutText(text: "before"))
		queue.enqueue(VNCProtocol.KeyEvent(isDown: false, key: 0))
		queue.setClipboardPaused(true)
		XCTAssertNil(queue.clipboardGeneration)
		queue.enqueue(VNCProtocol.ClientCutText(text: "during"))
		queue.setClipboardPaused(false)
		XCTAssertNotEqual(try XCTUnwrap(queue.clipboardGeneration), before)
		XCTAssertTrue(queue.dequeue() is VNCProtocol.KeyEvent)
		XCTAssertNil(queue.dequeue())
		queue.enqueue(VNCProtocol.ClientCutText(text: "after"))
		XCTAssertEqual((queue.dequeue() as? VNCProtocol.ClientCutText)?.text, "after")
	}
}
