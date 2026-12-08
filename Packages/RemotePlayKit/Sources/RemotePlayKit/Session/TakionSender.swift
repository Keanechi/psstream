import Foundation

/// Everything that sends on the Takion stream, behind one lock instead of the session actor, so
/// controller input goes out immediately instead of queueing behind incoming video work.
/// Key positions are reserved and the datagram queued under the same lock, so they stay increasing
/// on the wire (crypto.md 4.3). @unchecked Sendable: all state is guarded by `lock`.
final class TakionSender: @unchecked Sendable, InputSink {
    private let lock = NSLock()
    private var link: Link?
    private var tag: UInt32 = 0
    private var local: StreamCrypt.Cipher?
    private var position: UInt64 = 0
    private var nextTSN: UInt32
    private var unacked: [UInt32: (packet: [UInt8], sends: Int)] = [:]
    private var inputSequence: UInt16 = 0
    private var encoder = InputEncoder()
    private var current = ControllerState()
    private var historyResend: Task<Void, Never>?
    private var mic = MicPacketizer()

    /// Largest packet we send as one DATA chunk: launch spec MTU − 50 (transport.md 5.1). Bigger messages
    /// (only BIG, in VPN mode) are split into several chunks.
    var chunkLimit = Int.max

    init(firstTSN: UInt32) { nextTSN = firstTSN }

    func configure(link: Link, consoleTag: UInt32) { lock.withLock { self.link = link; tag = consoleTag } }
    func setLocal(_ cipher: StreamCrypt.Cipher) { lock.withLock { local = cipher } }
    var isReady: Bool { lock.withLock { local != nil } }
    var unackedCount: Int { lock.withLock { unacked.count } }

    // MARK: DATA and control chunks (transport.md 3, 5)

    func sendData(_ message: [UInt8], channel: UInt16) {
        lock.withLock {
            for chunk in Takion.dataChunks(firstTSN: nextTSN, channel: channel, data: message, limit: chunkLimit) {
                let tsn = nextTSN
                nextTSN &+= 1
                let plain = Takion.control(tag: tag, chunk: .data, flags: chunk.flags, payload: chunk.payload)
                unacked[tsn] = (plain, 1)   // kept unsealed: each resend gets a fresh key position
                link?.sendNow(seal(plain))
            }
        }
    }

    func sendControl(_ chunk: Takion.Chunk, _ payload: [UInt8]) {
        lock.withLock { link?.sendNow(seal(Takion.control(tag: tag, chunk: chunk, payload: payload))) }
    }

    /// Cumulative ack: everything at or before `tsn` is done. transport.md 5.4.
    func ack(_ tsn: UInt32) {
        lock.withLock { unacked = unacked.filter { Int32(bitPattern: $0.key &- tsn) > 0 } }
    }

    /// Resend unacked DATA (call every 200 ms; give up after 25). transport.md 5.4.
    func resendUnacked() {
        lock.withLock {
            for (tsn, entry) in unacked {
                if entry.sends >= 25 { unacked[tsn] = nil; continue }
                unacked[tsn] = (entry.packet, entry.sends + 1)
                link?.sendNow(seal(entry.packet))
            }
        }
    }

    /// Congestion report, 15 bytes. transport.md 8.
    func sendCongestion(received: Int, lost: Int) {
        lock.withLock { link?.sendNow(seal([0x05, 0, 0] + be(UInt16(clamping: received)) + be(UInt16(clamping: lost)) + [0, 0, 0, 0, 0, 0, 0, 0])) }
    }

    // MARK: Microphone (S-019 4.3)

    /// One 40-byte Opus frame → one type 3 packet: payload encrypted at p + 16, p at offset 14,
    /// GMAC over the whole packet (MAC field zero) at p, written at offset 10. Wrong-size frames are dropped.
    func sendMic(_ frame: [UInt8]) {
        lock.withLock {
            guard let local, let plain = mic.next(frame) else { return }
            link?.sendNow(Self.sealMic(plain, cipher: local, at: reserve(plain.payload.count + 16)))
        }
    }

    static func sealMic(_ plain: (header: [UInt8], payload: [UInt8]), cipher: StreamCrypt.Cipher, at p: UInt64) -> [UInt8] {
        var packet = plain.header + cipher.crypt(plain.payload, at: p + 16)
        packet.replaceSubrange(14..<18, with: be(UInt32(truncatingIfNeeded: p)))
        packet.replaceSubrange(10..<14, with: cipher.mac(packet, at: p))
        return packet
    }

    // MARK: Input (input.md 1-3)

    /// New controller state: a state packet now, plus one history packet per new event.
    func send(_ state: ControllerState) async {
        let history: (sequence: UInt16, countMinusOne: UInt8, bytes: [UInt8])? = lock.withLock {
            current = state
            guard local != nil else { return nil }
            sendInputStateLocked()
            for _ in encoder.events(for: state) {
                if let h = encoder.historyPayload { sendInputLocked(type: 0x01, sequence: h.sequence, countMinusOne: h.countMinusOne, payload: h.bytes) }
            }
            return encoder.historyPayload
        }
        guard let history else { return }
        // Resend the newest history packet at 20/50/100/200 ms so a lost release can't stick. input.md 3.3.
        let task = Task { [weak self] in
            var elapsed = 0
            for at in [20, 50, 100, 200] {
                try? await Task.sleep(for: .milliseconds(at - elapsed))
                elapsed = at
                if Task.isCancelled { return }
                self?.lock.withLock { self?.sendInputLocked(type: 0x01, sequence: history.sequence, countMinusOne: history.countMinusOne, payload: history.bytes) }
            }
        }
        lock.withLock { historyResend?.cancel(); historyResend = task }
    }

    /// Keep-alive with the current sticks (every 200 ms).
    func sendInputState() { lock.withLock { sendInputStateLocked() } }

    func cancel() { lock.withLock { historyResend?.cancel(); link = nil } }

    // MARK: Locked helpers

    private func sendInputStateLocked() {
        sendInputLocked(type: 0x06, sequence: inputSequence, countMinusOne: 0, payload: InputEncoder.statePayload(current))
        inputSequence &+= 1
    }

    /// Types 1 and 6: encrypted at p+16, MACed at p with the key-position field in place. input.md 1.
    private func sendInputLocked(type: UInt8, sequence: UInt16, countMinusOne: UInt8, payload: [UInt8]) {
        guard let local else { return }
        let p = reserve(payload.count + 16)
        var packet: [UInt8] = [type] + be(sequence) + [countMinusOne] + be(UInt32(truncatingIfNeeded: p)) + [0, 0, 0, 0]
            + local.crypt(payload, at: p + 16)
        packet.replaceSubrange(8..<12, with: local.mac(packet, at: p))
        link?.sendNow(packet)
    }

    /// Reserve a key position and MAC a type 0/5 packet (key-position field zeroed during MAC). crypto.md 4.2-4.3.
    private func seal(_ packet: [UInt8]) -> [UInt8] {
        guard let local, let offsets = Takion.fieldOffsets(packet[0] & 0x0F) else { return packet }
        let p = reserve(packet.count)
        var out = packet
        out.replaceSubrange(offsets.keyPosition..<offsets.keyPosition + 4, with: [0, 0, 0, 0])
        out.replaceSubrange(offsets.mac..<offsets.mac + 4, with: [0, 0, 0, 0])
        out.replaceSubrange(offsets.mac..<offsets.mac + 4, with: local.mac(out, at: p))
        out.replaceSubrange(offsets.keyPosition..<offsets.keyPosition + 4, with: be(UInt32(truncatingIfNeeded: p)))
        return out
    }

    /// Reference client advances n + (n mod 16). crypto.md 4.3.
    private func reserve(_ n: Int) -> UInt64 {
        let p = position
        position += UInt64(n + n % 16)
        return p
    }
}
