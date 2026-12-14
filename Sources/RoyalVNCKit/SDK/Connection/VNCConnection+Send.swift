// MARK: - Client to Server Messages
extension VNCConnection {
	func startSendLoop() {
		logger.logDebug("Starting send loop")

		// Only this task writes to the network after the initial handshake.
		// A buffered wakeup avoids polling and can't miss a concurrent enqueue.
		sendTask = Task(priority: taskPriority) {
			for await _ in clientToServerMessageQueue.wakeups.stream {
				while !state.disconnectRequested, connection.isReady,
					  let message = clientToServerMessageQueue.dequeue() {
					do {
						try await message.send(connection: connection)
					} catch {
						handleBreakingError(error)
						return
					}
				}
			}
		}
	}
}
