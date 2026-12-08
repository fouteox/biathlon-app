import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Opens a WebSocket for a client and gives the text of each message it receives, until it closes
/// or fails; ending the iteration closes it. Tests pass canned messages instead of the network.
public typealias WebSocketTransport = @Sendable (URLRequest) -> AsyncThrowingStream<String, any Error>

extension URLSession {
    /// Opens the clients' WebSockets in this session. A ping every 30 seconds, which the server's
    /// runtime answers without waking its object, keeps an idle connection open and notices a lost
    /// one, which then ends the messages with its error.
    public var webSocketTransport: WebSocketTransport {
        { request in
            AsyncThrowingStream { continuation in
                let socket = self.webSocketTask(with: request)
                // Until the socket closes or fails, as cancelling it below does.
                Task {
                    do {
                        while true {
                            switch try await socket.receive() {
                            case .string(let text): continuation.yield(text)
                            case .data(let data): continuation.yield(String(decoding: data, as: UTF8.self))
                            @unknown default: continue
                            }
                        }
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                let pinging = Task {
                    while (try? await Task.sleep(for: .seconds(30))) != nil {
                        socket.sendPing { error in
                            // Fails `receive()`, which ends the messages.
                            if error != nil { socket.cancel() }
                        }
                    }
                }
                continuation.onTermination = { _ in
                    pinging.cancel()
                    socket.cancel(with: .goingAway, reason: nil)
                }
                socket.resume()
            }
        }
    }
}
