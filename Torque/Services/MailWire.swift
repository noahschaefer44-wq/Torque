import Foundation
import Network
import Security
import TorqueCore

/// Eine TLS-Verbindung zu einem Mailserver. Jeder Schritt hat ein Zeitlimit, danach ist die Verbindung zu.
/// Zeigt keine Inhalte und schreibt nichts ins Protokoll.
final class MailWire: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "torque.mail.wire")

    /// `startTLS` nur für smtp.mail.me.com:587, siehe `StartTLS`.
    init(host: String, port: UInt16, startTLS: Bool = false) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 15
        let parameters: NWParameters
        if startTLS {
            parameters = NWParameters(tls: nil, tcp: tcp)
            let framer = NWProtocolFramer.Options(definition: StartTLS.definition)
            parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        } else {
            parameters = NWParameters(tls: Self.tls(host), tcp: tcp)
        }
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: parameters)
        Self.track(self)
    }

    fileprivate static func tls(_ host: String) -> NWProtocolTLS.Options {
        let o = NWProtocolTLS.Options()
        // Der Name wird gegen das Zertifikat geprüft. Beim späteren TLS kennt iOS ihn nicht von selbst.
        sec_protocol_options_set_tls_server_name(o.securityProtocolOptions, host)
        sec_protocol_options_set_min_tls_protocol_version(o.securityProtocolOptions, .TLSv12)
        return o
    }

    func open() async throws {
        try await NetGate.shared.check()
        let connection = connection, queue = queue
        try await wait(20) { (once: MailOnce<Void>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.finish(.success(()))
                case .waiting(let e), .failed(let e): once.finish(.failure(Self.map(e)))
                case .cancelled: once.finish(.failure(MailError.offline))
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    func send(_ data: Data) async throws {
        let connection = connection
        try await wait(30) { (once: MailOnce<Void>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { once.finish(.failure(Self.map(error))) } else { once.finish(.success(())) }
            })
        }
    }

    func receive() async throws -> Data {
        let connection = connection
        return try await wait(30) { (once: MailOnce<Data>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                if let data, !data.isEmpty { once.finish(.success(data)) }
                else { once.finish(.failure(error.map(Self.map) ?? MailError.offline)) }
            }
        }
    }

    func close() { connection.cancel() }

    private static func map(_ e: NWError) -> MailError {
        if case .tls = e { return .tls }
        return .offline
    }

    private func wait<T>(_ seconds: Double, _ start: @escaping @Sendable (MailOnce<T>) -> Void) async throws -> T {
        try Task.checkCancellation()
        let connection = connection, queue = queue
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
                let once = MailOnce(c)
                queue.async { start(once) }
                queue.asyncAfter(deadline: .now() + seconds) {
                    if once.finish(.failure(MailError.timeout)) { connection.cancel() }
                }
            }
        } onCancel: { connection.cancel() }
    }

    // MARK: Offline-Schalter

    private static let lock = NSLock()
    nonisolated(unsafe) private static let live = NSHashTable<MailWire>.weakObjects()
    private static func track(_ w: MailWire) { lock.lock(); live.add(w); lock.unlock() }
    /// Beendet laufende Übertragungen sofort.
    static func cancelAll() {
        lock.lock()
        let all = live.allObjects
        lock.unlock()
        all.forEach { $0.close() }
    }
}

/// STARTTLS für iCloud. NWConnection kann TLS nicht nachträglich einschalten, ein Framer schon: Er führt das kurze
/// Gespräch im Klartext (Begrüßung, EHLO, STARTTLS) und setzt danach mit `prependApplicationProtocol` TLS über sich.
/// Reihenfolge laut developer.apple.com/forums/thread/129962: TLS davor, Durchreichen ein und aus, dann bereit.
/// `ready` meldet die Verbindung erst nach dem TLS-Handschlag. Vorher kann niemand etwas senden, also auch kein Passwort.
private final class StartTLS: NWProtocolFramerImplementation {
    static let label = "STARTTLS"
    static let definition = NWProtocolFramer.Definition(implementation: StartTLS.self)
    private static let host = "smtp.mail.me.com"

    private var reader = MailSMTP.Reader()
    private var step = 0
    private var done = false

    required init(framer: NWProtocolFramer.Instance) {}
    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .willMarkReady }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while !done {
            var bytes = Data()
            let parsed = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 4096) { buffer, _ in
                guard let buffer, !buffer.isEmpty else { return 0 }
                bytes = Data(buffer)
                return buffer.count
            }
            guard parsed, !bytes.isEmpty else { return 0 }
            reader.append(bytes)
            do {
                while !done, let reply = try reader.next() { try answer(reply, framer) }
            } catch {
                done = true
                framer.markFailed(error: nil)
            }
        }
        return 0
    }

    private func answer(_ r: MailSMTP.Reply, _ framer: NWProtocolFramer.Instance) throws {
        switch step {
        case 0 where r.code == 220:
            framer.writeOutput(data: Data("EHLO [127.0.0.1]\r\n".utf8))
        case 1 where r.code == 250 && r.lines.contains { $0.uppercased().hasPrefix("STARTTLS") }:
            framer.writeOutput(data: Data("STARTTLS\r\n".utf8))
        case 2 where r.code == 220 && reader.isDrained:
            // Übrige Klartextbytes wären eingeschleust, dann bricht `isDrained` ab.
            done = true
            try framer.prependApplicationProtocol(options: MailWire.tls(Self.host))
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
        default: throw MailError.tls
        }
        step += 1
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {}
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}
