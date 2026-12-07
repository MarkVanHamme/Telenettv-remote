import Compression
import Foundation
import Network

/// Eenvoudige WebSocket-client (RFC 6455) bovenop Network.framework.
///
/// We gebruiken bewust niet `URLSessionWebSocketTask`: die verbreekt de verbinding met
/// "Protocol error" bij sommige frames die de MQTT-broker van Telenet stuurt (o.a. het
/// statusbericht van een box in stand-by). Deze implementatie is toleranter: ze
/// ondersteunt gefragmenteerde berichten, ping/pong, en permessage-deflate-frames.
final class WebSocketConnection {
    enum Event {
        case open
        case data(Data)
        case closed(String)
    }

    /// Wordt aangeroepen op de queue die bij `init` werd meegegeven.
    var onEvent: ((Event) -> Void)?

    private let url: URL
    private let protocols: [String]
    private let queue: DispatchQueue
    private var connection: NWConnection?
    private var handshakeDone = false
    private var closed = false
    private var buffer = Data()
    private var fragments = Data()
    private var fragmentCompressed = false

    init(url: URL, protocols: [String], queue: DispatchQueue) {
        self.url = url
        self.protocols = protocols
        self.queue = queue
    }

    // MARK: - Publieke API

    func start() {
        guard let host = url.host else { finish("Ongeldige broker-URL"); return }
        let secure = url.scheme == "wss" || url.scheme == "https"
        let port = NWEndpoint.Port(integerLiteral: UInt16(url.port ?? (secure ? 443 : 80)))
        let params: NWParameters = secure ? .tls : .tcp
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.sendHandshake(host: host)
                self.receive()
            case .failed(let error):
                self.finish("Netwerkfout: \(error.localizedDescription)")
            case .waiting(let error):
                self.finish("Geen verbinding: \(error.localizedDescription)")
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// Verstuurt een binair bericht (gemaskeerd, zoals vereist voor clients).
    func send(_ data: Data) {
        guard handshakeDone, !closed else { return }
        sendFrame(opcode: 0x2, payload: data)
    }

    func cancel() {
        guard !closed else { return }
        closed = true
        if handshakeDone { sendFrame(opcode: 0x8, payload: Data([0x03, 0xE8])) } // 1000: normal
        connection?.cancel()
        connection = nil
    }

    // MARK: - Handshake

    private func sendHandshake(host: String) {
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?\(query)" }
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        var request = "GET \(path) HTTP/1.1\r\n"
        request += "Host: \(host)\r\n"
        request += "Upgrade: websocket\r\n"
        request += "Connection: Upgrade\r\n"
        request += "Sec-WebSocket-Key: \(key)\r\n"
        request += "Sec-WebSocket-Version: 13\r\n"
        if !protocols.isEmpty {
            request += "Sec-WebSocket-Protocol: \(protocols.joined(separator: ", "))\r\n"
        }
        request += "\r\n"
        connection?.send(content: Data(request.utf8), completion: .contentProcessed { [weak self] error in
            if let error { self?.finish("Handshake mislukt: \(error.localizedDescription)") }
        })
    }

    private func handleHandshake() {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return }
        let header = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        let statusLine = header.components(separatedBy: "\r\n").first ?? ""
        guard statusLine.contains(" 101") else {
            finish("Broker weigerde WebSocket: \(statusLine)")
            return
        }
        handshakeDone = true
        onEvent?(.open)
    }

    // MARK: - Ontvangen

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                if !self.handshakeDone { self.handleHandshake() }
                if self.handshakeDone { self.processFrames() }
            }
            if let error {
                self.finish("Verbinding verbroken: \(error.localizedDescription)")
            } else if isComplete {
                self.finish("Verbinding gesloten door de broker")
            } else if !self.closed {
                self.receive()
            }
        }
    }

    private func processFrames() {
        while !closed {
            let bytes = [UInt8](buffer)
            guard bytes.count >= 2 else { return }
            let fin = bytes[0] & 0x80 != 0
            let rsv1 = bytes[0] & 0x40 != 0
            let opcode = bytes[0] & 0x0F
            // Kapot frame (ongeldige opcode of RSV2/RSV3): de framing is niet meer te
            // vertrouwen, dus verbinding sluiten zodat er opnieuw verbonden wordt.
            if bytes[0] & 0x30 != 0 || (3...7).contains(opcode) || opcode > 0xA {
                finish("Ongeldig WebSocket-frame ontvangen")
                return
            }
            let masked = bytes[1] & 0x80 != 0
            var length = Int(bytes[1] & 0x7F)
            var offset = 2
            if length == 126 {
                guard bytes.count >= 4 else { return }
                length = Int(bytes[2]) << 8 | Int(bytes[3])
                offset = 4
            } else if length == 127 {
                guard bytes.count >= 10 else { return }
                length = bytes[2..<10].reduce(0) { $0 << 8 | Int($1) }
                offset = 10
            }
            var mask: [UInt8] = []
            if masked {
                guard bytes.count >= offset + 4 else { return }
                mask = Array(bytes[offset..<offset + 4])
                offset += 4
            }
            // Werkrond voor een fout in de broker: soms kondigt een frame een te grote lengte
            // aan en volgt het échte volgende frame (header 82 7E …) al middenin de payload.
            // Die bytecombinatie komt niet voor in de MQTT-berichten (topics en JSON), dus we
            // kappen het frame daar af en lezen verder vanaf de ingebedde header.
            let available = min(bytes.count, offset + length)
            if !masked, opcode == 0x2, available - offset > 1,
               let cut = ((offset + 1)..<(available - 1)).first(where: { bytes[$0] == 0x82 && bytes[$0 + 1] == 0x7E }) {
                dlog("WS: foute framelengte van de broker hersteld (\(length) -> \(cut - offset) bytes)")
                length = cut - offset
            }
            guard bytes.count >= offset + length else { return }
            var payload = Array(bytes[offset..<offset + length])
            if masked { for i in payload.indices { payload[i] ^= mask[i % 4] } }
            buffer.removeFirst(offset + length)

            handleFrame(opcode: opcode, fin: fin, compressed: rsv1, payload: Data(payload))
        }
    }

    private func handleFrame(opcode: UInt8, fin: Bool, compressed: Bool, payload: Data) {
        switch opcode {
        case 0x0: // vervolg van een gefragmenteerd bericht
            fragments.append(payload)
            if fin { deliver(fragments, compressed: fragmentCompressed); fragments.removeAll() }
        case 0x1, 0x2: // tekst / binair
            if fin {
                deliver(payload, compressed: compressed)
            } else {
                fragments = payload
                fragmentCompressed = compressed
            }
        case 0x8: // close
            let code = payload.count >= 2 ? Int(payload[0]) << 8 | Int(payload[1]) : 1005
            finish("Broker sloot de verbinding (\(code))")
        case 0x9: // ping -> pong
            sendFrame(opcode: 0xA, payload: payload)
        default: // pong of onbekend: negeren
            break
        }
    }

    private func deliver(_ data: Data, compressed: Bool) {
        if compressed {
            guard let inflated = Self.inflate(data) else {
                dlog("WS: kon gecomprimeerd frame niet decoderen (\(data.count) bytes)")
                return
            }
            onEvent?(.data(inflated))
        } else {
            onEvent?(.data(data))
        }
    }

    /// permessage-deflate: raw DEFLATE met de afsluitende 00 00 FF FF weggelaten.
    private static func inflate(_ data: Data) -> Data? {
        let input = data + Data([0x00, 0x00, 0xFF, 0xFF])
        var capacity = max(input.count * 8, 4096)
        while capacity <= 16 * 1024 * 1024 {
            var output = Data(count: capacity)
            let written = output.withUnsafeMutableBytes { out in
                input.withUnsafeBytes { inp in
                    compression_decode_buffer(
                        out.bindMemory(to: UInt8.self).baseAddress!, capacity,
                        inp.bindMemory(to: UInt8.self).baseAddress!, input.count,
                        nil, COMPRESSION_ZLIB)
                }
            }
            if written == 0 { return nil }
            if written < capacity { return output.prefix(written) }
            capacity *= 4
        }
        return nil
    }

    // MARK: - Versturen

    private func sendFrame(opcode: UInt8, payload: Data) {
        var frame = Data([0x80 | opcode])
        let count = payload.count
        if count < 126 {
            frame.append(0x80 | UInt8(count))
        } else if count <= 0xFFFF {
            frame.append(0x80 | 126)
            frame.append(UInt8(count >> 8))
            frame.append(UInt8(count & 0xFF))
        } else {
            frame.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) { frame.append(UInt8((count >> shift) & 0xFF)) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        frame.append(contentsOf: mask)
        var masked = [UInt8](payload)
        for i in masked.indices { masked[i] ^= mask[i % 4] }
        frame.append(contentsOf: masked)
        connection?.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error { self?.finish("Versturen mislukt: \(error.localizedDescription)") }
        })
    }

    // MARK: - Afsluiten

    private func finish(_ reason: String) {
        guard !closed else { return }
        closed = true
        dlog("WS afgesloten: \(reason)")
        connection?.cancel()
        connection = nil
        onEvent?(.closed(reason))
    }

    private func dlog(_ message: @autoclosure () -> String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[TVRemote] \(message())\n".utf8))
        #endif
    }
}
