import Foundation

/// One Remote Play session: init → ctrl (TCP 9295) → Takion handshake, BIG/BANG, STREAMINFO (UDP 9296).
/// Spec: private clean-room spec session.md and transport.md (S-011). Video/audio are counted, not decoded yet.
public actor RemotePlaySession: InputSink {
    public enum Phase: Sendable, Equatable {
        case connecting(String)
        /// Keys exchanged and STREAMINFO received: media is flowing.
        case streaming
        case failed(String)
        case ended(String)
    }

    public struct Stats: Sendable, Equatable {
        public var videoPackets = 0
        public var audioPackets = 0
        public var otherPackets = 0
        public var bytesReceived = 0
        public var macFailures = 0
        public var videoProfiles: [String] = []
        public var bitrateKbps = 0
        public var sessionIDLength = 0
        public var framesAssembled = 0
        public var framesRecoveredByFEC = 0
        public var framesLost = 0
        public var rttMs: Double = 0
        /// Bitrate the console is aiming for, CONNECTIONQUALITY field 1 (next-phase-answers.md 1.2).
        /// Unit probably kbps (OPEN_QUESTIONS B2). 0 until the console sends one.
        public var consoleTargetKbps = 0
    }

    public struct Update: Sendable { public var phase: Phase; public var stats: Stats }

    /// The console's text field. S-019 5.2.
    public enum KeyboardEvent: Sendable, Equatable {
        /// Show a text field with this text.
        case opened(String)
        /// The console changed the text (its own edit, or an echo of ours).
        case changed(String)
        /// The console closed it itself.
        case closed
    }

    public nonisolated let updates: AsyncStream<Update>
    private let continuation: AsyncStream<Update>.Continuation

    private let host: String
    private let registKey: [UInt8]
    private let rpKey: [UInt8]
    private let launch: LaunchSpec
    private let log: @Sendable (String) -> Void
    /// Complete Annex B frames (STREAMINFO parameter sets prepended until that profile's frames carry their own). Called on the session actor.
    /// (frame, uptime when its first packet arrived).
    private let onFrame: @Sendable ([UInt8], Double) -> Void
    private var firstPacketAt: [UInt16: Double] = [:]
    /// Opus packets in play order, with the console's audio header. Called on the session actor.
    private let onAudio: @Sendable (AudioHeader, [[UInt8]]) -> Void
    private var audioHeader: AudioHeader?
    private let onFeedback: @Sendable (ControllerFeedback) -> Void
    private let onKeyboard: @Sendable (KeyboardEvent) -> Void
    /// 0x0023 counter: 1 for the first message, then +1, for the whole session. S-019 5.3.
    private var keyboardCounter: UInt32 = 0
    private var audioSorter = AudioFrameSorter()
    private var assembler = FrameAssembler()
    private var codecHeaders: [[UInt8]] = []
    /// Profiles whose frames carry their own parameter sets: we stop prepending the STREAMINFO header there,
    /// so the decoder never flips between two different sets.
    private var inBandSets = Set<Int>()
    private var activeProfile: Int?
    private var lastIDRRequest = ContinuousClock.now - .seconds(10)

    private var phase: Phase = .connecting("Connecting") { didSet { publish() } }
    private var stats = Stats()
    private var tasks: [Task<Void, Never>] = []
    /// Set by stop(): a start() still in flight (e.g. waiting for the console to release) must not open anything.
    private var stopped = false
    private var ctrl: Link?
    private var udp: Link?

    // ctrl channel state (session.md 4)
    private var rpCrypt: RPCrypt?
    private var localCounter: UInt64 = 5
    private var remoteCounter: UInt64 = 0
    private var sessionID: String?

    // Takion state (transport.md)
    private let clientTag = UInt32.random(in: 1...UInt32.max)
    private var consoleTag: UInt32 = 0
    private let sender: TakionSender
    private var seenTSNs = Set<UInt32>()
    private let exchange = StreamCrypt.KeyExchange()
    private var remote: StreamCrypt.Cipher?
    /// STREAMINFO that arrived before BANG, handled once the keys exist. transport.md 6.6.
    private var pendingStreamInfo: [UInt8]?
    private var remotePosition: UInt64 = 0
    private var gotStreamInfo = false
    private var rateBytes = 0
    private var rateStart = ContinuousClock.now

    public init(
        host: String, registKey: [UInt8], rpKey: [UInt8], launch: LaunchSpec = LaunchSpec(),
        log: @escaping @Sendable (String) -> Void = { _ in },
        onFrame: @escaping @Sendable ([UInt8], Double) -> Void = { _, _ in },
        onAudio: @escaping @Sendable (AudioHeader, [[UInt8]]) -> Void = { _, _ in },
        onFeedback: @escaping @Sendable (ControllerFeedback) -> Void = { _ in },
        onKeyboard: @escaping @Sendable (KeyboardEvent) -> Void = { _ in }
    ) {
        self.onFeedback = onFeedback
        self.onKeyboard = onKeyboard
        self.onFrame = onFrame
        self.onAudio = onAudio
        self.host = host
        self.registKey = registKey
        self.rpKey = rpKey
        self.launch = launch
        let start = ContinuousClock.now
        self.log = { text in
            let t = ContinuousClock.now - start
            log(String(format: "%6.2f ", Double(t.components.seconds) + Double(t.components.attoseconds) / 1e18) + text)
        }
        (updates, continuation) = AsyncStream.makeStream(of: Update.self, bufferingPolicy: .bufferingNewest(8))
        sender = TakionSender(firstTSN: clientTag)
        if launch.mtu < 1454 { sender.chunkLimit = launch.mtu - 50 } // VPN mode
    }

    private func logError(_ text: String) { log(text) }

    private func publish() { continuation.yield(Update(phase: phase, stats: stats)) }

    // MARK: Start / stop

    public func start() async {
        do {
            phase = .connecting("Connecting")
            let crypt = try await sessionInitWaitingForRelease()
            try checkNotStopped()
            rpCrypt = crypt
            try await Task.sleep(for: .milliseconds(10)) // session.md 1 step 5
            try checkNotStopped()
            try await openCtrl(crypt: crypt)
            try checkNotStopped()
            phase = .connecting("Starting stream")
            try await openStream(crypt: crypt)
            try checkNotStopped()
        } catch {
            // Cancelled or stopped while starting: whoever stopped us runs the clean teardown (rest mode,
            // DISCONNECT). Closing ctrl/udp here first would race it and skip both.
            if stopped || error is CancellationError {
                log("start cancelled")
                return
            }
            log("session failed: \(error)")
            if case .connecting = phase { phase = .failed(Self.describe(error)) }
            await stop(sendDisconnect: false)
        }
    }

    /// Clean end: optional rest mode (ctrl 0x0050, sent first), then stream DISCONNECT, then close
    /// ctrl and the stream. S-011 session.md 4.1, 5; transport.md 6.8.
    public func stop(sendDisconnect: Bool = true, restConsole: Bool = false) async {
        stopped = true
        if restConsole, ctrl != nil, sessionID != nil {
            try? await sendCtrl(.standby, [])
            log("sent rest mode")
            try? await Task.sleep(for: .milliseconds(150))
        }
        if sendDisconnect, udp != nil, consoleTag != 0 {
            try? await sendData(Takion.disconnect, channel: 1)
            try? await Task.sleep(for: .milliseconds(100)) // let the datagram leave before the socket closes
        }
        tasks.forEach { $0.cancel() }
        sender.cancel()
        tasks.removeAll()
        ctrl?.cancel(); udp?.cancel()
        ctrl = nil; udp = nil
        if case .failed = phase {} else if case .ended = phase {} else { phase = .ended("Disconnected") }
        continuation.finish()
    }

    private func checkNotStopped() throws { if stopped { throw CancellationError() } }

    // MARK: Session init (session.md 2)

    /// The console can still hold our previous session for a few seconds (refused TCP, or 0x80108b10
    /// "in use"). Retry for ~15 s instead of failing at once. SessionLifecycle.reconnectDelays.
    private func sessionInitWaitingForRelease() async throws -> RPCrypt {
        var delays = SessionLifecycle.reconnectDelays[...]
        while true {
            do {
                return try await sessionInit()
            } catch where SessionLifecycle.isRetryable(error) && !delays.isEmpty {
                log("init refused (\(error)); waiting for the console to release the last session")
                try checkNotStopped()
                phase = .connecting(Self.waitingForRelease)
                try await Task.sleep(for: delays.removeFirst())
                try checkNotStopped()
            }
        }
    }

    /// Phase text while waiting for the console to let go of the previous session.
    public static let waitingForRelease = "Waiting for PS5 to release the last session…"

    /// After coming back from the background: ask for a fresh keyframe. transport.md 6.8.
    public func requestKeyframe() async {
        guard gotStreamInfo else { return }
        sender.sendData(Takion.envelope(.idrRequest), channel: 2)
        log("keyframe requested")
    }

    private func sessionInit() async throws -> RPCrypt {
        let header = RegistrationResult(registKey: registKey, rpKey: rpKey, mac: "", nickname: nil).registKeyHeader
        let raw = try await Registrar.exchange(host: host, port: Registration.port, using: .tcp,
                                               send: SessionMessages.initRequest(host: host, registKeyHeader: header),
                                               timeout: .seconds(8), readToEnd: true)
        let nonce = try SessionMessages.parseInit(raw)
        log("init ok")
        return RPCrypt.session(nonce: nonce, morning: rpKey)
    }

    // MARK: Ctrl (session.md 3-4)

    private func openCtrl(crypt: RPCrypt) async throws {
        let link = Link(host: host, port: Registration.port, udp: false)
        ctrl = link
        try await link.start()
        let request = SessionMessages.ctrlRequest(
            host: host, crypt: crypt, registKey: registKey, deviceID: SessionMessages.deviceID(), codec: launch.ctrlCodec)
        try await link.send(request)
        var buffer: [UInt8] = []
        while buffer.firstRange(of: Array("\r\n\r\n".utf8)) == nil {
            let chunk = try await withTimeout(.seconds(8)) { try await link.receive() }
            guard !chunk.isEmpty else { throw RegistrationError.network("ctrl closed") }
            buffer += chunk
        }
        let response = try SessionMessages.parseCtrl(buffer, crypt: crypt)
        if response.serverType != nil { remoteCounter = 1 }
        log("ctrl ok, server type \(response.serverType.map(String.init) ?? "-"), prohibit \(response.prohibited)")
        var pending = response.rest
        await handleCtrlFrames(&pending)
        let start = ContinuousClock.now
        while sessionID == nil {
            guard ContinuousClock.now - start < .seconds(10) else { throw RegistrationError.network("no session ID") }
            let chunk = try await withTimeout(.seconds(10)) { try await link.receive() }
            guard !chunk.isEmpty else { throw RegistrationError.network("ctrl closed before session ID") }
            pending += chunk
            guard await handleCtrlFrames(&pending) else { throw RegistrationError.network("unreadable ctrl message") }
        }
        // After the session ID, in the reference order: DualSense features (we announce a DualSense in
        // CONTROLLERCONNECTION), mic toggle `00 01 01 59` twice, display devices. session.md 4.1-4.2 (S-019 update).
        try await sendCtrl(.dualSenseFeatures, [0x00, 0x40, 0x00])
        try await sendCtrl(.dualSenseUnknown, [0xa0, 0xab, 0x51, 0xbd, 0xd1, 0x7e, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00])
        if launch.textEntry {
            try await sendCtrl(.keyboardEnable, SessionMessages.Keyboard.enable)
            try await sendCtrl(.keyboardEnableToggle, SessionMessages.Keyboard.enableToggle)
        }
        try await sendCtrl(.micToggle, [0x00, 0x01, 0x01, 0x59])
        try await sendCtrl(.micToggle, [0x00, 0x01, 0x01, 0x59])
        try await sendCtrl(.displayDevices, [0, 0, 0, 0])
        // Keep reading ctrl for heartbeats for the rest of the session.
        let reader = Task { [weak self] in
            var rest = pending
            while !Task.isCancelled {
                let chunk: [UInt8]
                do { chunk = try await link.receive() } catch {
                    await self?.ended("Lost the console (\(error))"); return
                }
                guard !chunk.isEmpty else { await self?.ended("Console closed the connection"); return }
                rest += chunk
                guard await self?.handleCtrlFrames(&rest) == true else {
                    await self?.ended("The console sent a control message PSSTream can't read.")
                    return
                }
            }
        }
        tasks.append(reader)
    }

    /// False when the channel is broken (a frame over `maxCtrlPayload`): the caller ends the session.
    private func handleCtrlFrames(_ buffer: inout [UInt8]) async -> Bool {
        guard let frames = SessionMessages.takeFrames(&buffer) else {
            log("ctrl frame over \(SessionMessages.maxCtrlPayload) bytes: ending")
            return false
        }
        for (type, encrypted) in frames {
            var payload = encrypted
            if !encrypted.isEmpty, let crypt = rpCrypt {
                payload = crypt.decrypt(encrypted, counter: remoteCounter)
                remoteCounter += 1
            }
            switch SessionMessages.MessageType(rawValue: type) {
            case .sessionID:
                // A real ID, or the spec's fallback when the console sends a placeholder such as
                // "InvalidSessionId" (seen live on Keane's PS5, OPEN_QUESTIONS S6). session.md 4.2.
                let parsed = SessionMessages.sessionID(fromDecrypted: payload)
                sessionID = parsed ?? SessionMessages.fallbackSessionID()
                stats.sessionIDLength = sessionID?.count ?? 0
                log("session id \(parsed == nil ? "placeholder (\(String(decoding: payload.dropFirst(), as: UTF8.self))), using fallback" : "ok")")
            case .heartbeatRequest:
                try? await sendCtrl(.heartbeatReply, [])
            case .keyboardOpened:
                if let text = SessionMessages.Keyboard.openedText(payload) { onKeyboard(.opened(text)) }
            case .keyboardChanged:
                if let text = SessionMessages.Keyboard.changedText(payload) { onKeyboard(.changed(text)) }
            case .keyboardClosed:
                onKeyboard(.closed)
            case .loginPINRequest:
                phase = .failed("The console asks for a login passcode. That isn't supported yet.")
            default:
                log("ctrl message 0x\(String(type, radix: 16)): \(payload.prefix(16).map { String(format: "%02x", $0) }.joined())")
            }
        }
        return true
    }

    private func sendCtrl(_ type: SessionMessages.MessageType, _ payload: [UInt8]) async throws {
        var body = payload
        if !payload.isEmpty, let crypt = rpCrypt {
            body = crypt.encrypt(payload, counter: localCounter)
            localCounter += 1
        }
        try await ctrl?.send(SessionMessages.frame(type: type.rawValue, payload: body))
    }

    private func ended(_ reason: String) async {
        log("ended: \(reason)")
        if case .failed = phase { await stop(sendDisconnect: false); return }
        phase = .ended(reason)
        await stop(sendDisconnect: false)
    }

    // MARK: Takion (transport.md 4-9)

    private func openStream(crypt: RPCrypt) async throws {
        let link = Link(host: host, port: Takion.port, udp: true)
        udp = link
        try await link.start()
        // INIT → INIT_ACK. Retry 3× with 5 s. transport.md 4.
        let initAck: Takion.ControlPacket = try await request(Takion.control(tag: 0, chunk: .initChunk, payload: Takion.initPayload(tag: clientTag)), expect: .initAck, on: link)
        guard let (tag, cookie) = Takion.parseInitAck(initAck.payload) else { throw RegistrationError.network("bad INIT_ACK") }
        consoleTag = tag
        _ = try await request(Takion.control(tag: consoleTag, chunk: .cookie, payload: cookie), expect: .cookieAck, on: link)
        sender.configure(link: link, consoleTag: consoleTag)
        log("takion handshake ok")

        let spec = launch.encrypted(crypt: crypt, handshakeKey: exchange.handshakeKey)
        try await sendData(Takion.big(sessionID: sessionID ?? "", launchSpec: spec, publicKey: exchange.publicKey, signature: exchange.signature), channel: 1)
        log("BIG sent")

        // Socket reader stamps each datagram as it comes off the socket and queues it, so time spent
        // waiting for this actor shows up in the assembly stage instead of hiding in the socket buffer.
        // Bounded: if this actor falls behind, drop the oldest datagrams (the stream drops late frames anyway,
        // Takion resends control data) instead of growing memory and latency without limit.
        // ponytail: 512 is ~150 ms at 40 Mbps; tune if high-bitrate streams show drops here.
        let (datagrams, inbox) = AsyncStream<([UInt8], Double)>.makeStream(bufferingPolicy: .bufferingNewest(512))
        let reader = Task { [weak self] in
            var dropped = 0
            while !Task.isCancelled {
                do {
                    let datagram = try await link.receive()
                    if datagram.isEmpty { continue }
                    if case .dropped = inbox.yield((datagram, ProcessInfo.processInfo.systemUptime)) {
                        dropped += 1
                        // Client-side loss, not network loss: the session actor fell behind.
                        if dropped % 256 == 1 { await self?.logError("receive queue full: \(dropped) datagrams dropped") }
                    }
                } catch {
                    await self?.logError("udp receive: \(error)")
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            inbox.finish()
        }
        let handler = Task { [weak self] in
            for await (datagram, arrived) in datagrams {
                await self?.receive(datagram, arrived: arrived)
            }
        }
        tasks += [reader, handler]
        tasks.append(Task { [weak self] in await self?.timers() })

        let start = ContinuousClock.now
        while !gotStreamInfo {
            if case .failed = phase { return }
            guard ContinuousClock.now - start < .seconds(15) else { throw RegistrationError.network("no BANG/STREAMINFO from the console") }
            try await Task.sleep(for: .milliseconds(50))
        }
        phase = .streaming
    }

    /// Send a handshake packet and wait for the matching chunk, retrying up to 3 times. transport.md 4.
    private func request(_ packet: [UInt8], expect: Takion.Chunk, on link: Link) async throws -> Takion.ControlPacket {
        for _ in 0..<3 {
            try await link.send(packet)
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                guard let datagram = try? await withTimeout(deadline - ContinuousClock.now, { try await link.receive() }) else { break }
                if let control = Takion.parseControl(datagram), control.tag == clientTag, control.chunk == expect.rawValue { return control }
            }
        }
        throw RegistrationError.network("no \(expect) from the console")
    }

    // MARK: Receive

    private var busy: Duration = .zero

    private func receive(_ p: [UInt8], arrived: Double) async {
        let began = ContinuousClock.now
        defer { busy += ContinuousClock.now - began }
        guard let first = p.first else { return }
        stats.bytesReceived += p.count
        rateBytes += p.count
        let type = first & 0x0F
        if remote != nil, !verifyMAC(p, type: type) {
            stats.macFailures += 1
            return
        }
        switch type {
        case 0:
            guard let control = Takion.parseControl(p), control.tag == clientTag else { return }
            await handleControl(control)
        case 2:
            if stats.videoPackets == 0 { log("first video packet, \(p.count) bytes") }
            stats.videoPackets += 1
            await handleVideo(p, arrived: arrived)
        case 3:
            stats.audioPackets += 1
            handleAudio(p)
        default: stats.otherPackets += 1
        }
    }

    /// Audio packet: payload at 19 (22 with flag 0x10); on PS5 byte 0 is a subtype (0x02 = DualSense
    /// haptics, not played yet), the rest is encrypted at key position + 16. transport.md 7, media.md 4.
    private func handleAudio(_ p: [UInt8]) {
        guard let remote, let header = audioHeader else { return }
        let start = p[0] & 0x10 != 0 ? 22 : 19
        guard p.count > start + 1, p[start] != 0x02 else { return }
        let data = remote.crypt(Array(p[(start + 1)...]), at: remotePosition + 16)
        let frames = audioSorter.frames(frameIndex: readBE16(p, 3), unitInfo: readBE32(p, 5), payload: data)
        if !frames.isEmpty { onAudio(header, frames) }
    }

    /// Video packet → decrypt at key position + 16 → reassemble. transport.md 7, media.md 3.
    private func handleVideo(_ p: [UInt8], arrived packetArrived: Double) async {
        guard let remote, p.count > 24 else { return }
        let payloadStart = p[0] & 0x10 != 0 ? 24 : 21
        let profile = Int(p[20] >> 5)
        let unitInfo = readBE32(p, 5)
        let frameIndex = readBE16(p, 3)
        if firstPacketAt[frameIndex] == nil {
            firstPacketAt[frameIndex] = packetArrived
            if firstPacketAt.count > 64 { firstPacketAt = firstPacketAt.filter { Int16(bitPattern: frameIndex &- $0.key) < 32 } }
        }
        let data = remote.crypt(Array(p[payloadStart...]), at: remotePosition + 16) // remotePosition set by verifyMAC
        for event in assembler.add(VideoUnit(frameIndex: readBE16(p, 3), unitInfo: unitInfo, data: data)) {
            switch event {
            case .frame(let index, let frame, let usedFEC):
                let arrived = firstPacketAt.removeValue(forKey: index) ?? packetArrived
                stats.framesAssembled += 1
                if usedFEC { stats.framesRecoveredByFEC += 1 }
                var out = frame
                // Parameter sets in front of every frame, not just the first (media.md 2): frames sent before
                // the video view is wired up are dropped, and a keyframe asked for later must still decode.
                // Once the stream carries its own sets, stop adding them to frames that have none: if they differ
                // from STREAMINFO's, the decoder would otherwise reconfigure on every frame. A keyframe without its
                // own sets still gets them, so a late view or a requested keyframe can always start decoding.
                let codec: VideoCodec = launch.hevc ? .hevc : .h264
                let hasOwnSets = AnnexB.hasParameterSets(frame, codec: codec)
                if hasOwnSets { inBandSets.insert(profile) }
                let needsSets = !hasOwnSets && (!inBandSets.contains(profile) || AnnexB.isKeyframe(frame, codec: codec))
                if profile < codecHeaders.count, needsSets { out = codecHeaders[profile] + frame }
                if profile != activeProfile, profile < codecHeaders.count {
                    activeProfile = profile
                    log("video profile \(profile), header \(codecHeaders[profile].prefix(8).map { String(format: "%02x", $0) }.joined()), frame starts \(frame.prefix(6).map { String(format: "%02x", $0) }.joined())")
                }
                onFrame(out, arrived)
            case .lost(let from, let to):
                stats.framesLost = assembler.framesLost
                try? await sendData(Takion.envelope(.corruptFrame, field: 6, Protobuf.field(1, varint: UInt64(from)) + Protobuf.field(2, varint: UInt64(to))), channel: 2)
                // Ask for a keyframe, at most once a second. media.md 3.4.
                if ContinuousClock.now - lastIDRRequest > .seconds(1) {
                    lastIDRRequest = .now
                    try? await sendData(Takion.envelope(.idrRequest), channel: 2)
                }
            }
        }
    }

    private func handleControl(_ control: Takion.ControlPacket) async {
        if control.chunk != Takion.Chunk.data.rawValue { log("rx chunk \(control.chunk) len \(control.payload.count)") }
        switch Takion.Chunk(rawValue: control.chunk) {
        case .data:
            guard let data = Takion.parseData(control.payload) else { return }
            try? await sendControl(.dataAck, Takion.dataAckPayload(tsn: data.tsn))
            log("rx DATA tsn \(data.tsn) ch \(data.channel) type \(data.dataType) len \(data.data.count)")
            guard seenTSNs.insert(data.tsn).inserted else { return }
            if let feedback = ControllerFeedback.parse(dataType: data.dataType, data.data) { onFeedback(feedback); return }
            guard data.dataType == 0 else { return }
            await handleMessage(data.data)
        case .dataAck:
            if let tsn = Takion.parseDataAck(control.payload) {
                sender.ack(tsn)
            }
        default:
            break
        }
    }

    private func handleMessage(_ message: [UInt8]) async {
        guard let fields = Protobuf.decode(message), let kind = fields.varint(1) else { return }
        switch Takion.Kind(rawValue: kind) {
        case .bang:
            guard let bang = fields.bytes(3).flatMap(Protobuf.decode) else { return }
            let accepted = bang.varint(3) == 1 && bang.varint(4) == 1
            log("BANG: key accepted \(bang.varint(3) ?? 9), version accepted \(bang.varint(4) ?? 9), console version \(bang.varint(1) ?? 0)")
            guard accepted, let consoleKey = bang.bytes(8), let secret = exchange.sharedSecret(with: consoleKey) else {
                phase = .failed("The console didn't accept the stream key exchange.")
                return
            }
            sender.setLocal(StreamCrypt.Cipher(sharedSecret: secret, handshakeKey: exchange.handshakeKey, direction: 2))
            remote = StreamCrypt.Cipher(sharedSecret: secret, handshakeKey: exchange.handshakeKey, direction: 3)
            log("stream keys derived")
            if let pending = pendingStreamInfo {
                pendingStreamInfo = nil
                await handleMessage(pending)
            }
        case .streamInfo:
            // "The console may send STREAMINFO before the client has processed BANG. Buffer it." transport.md 6.6.
            guard remote != nil else {
                pendingStreamInfo = message
                log("STREAMINFO before BANG: buffered")
                return
            }
            guard let info = fields.bytes(15).flatMap(Protobuf.decode) else { return }
            let profiles = info.allBytes(1).compactMap(Protobuf.decode)
            stats.videoProfiles = profiles.map { "\($0.varint(1) ?? 0)×\($0.varint(2) ?? 0)" }
            codecHeaders = profiles.map { $0.bytes(3) ?? [] }
            inBandSets = []
            audioHeader = info.bytes(2).flatMap(AudioHeader.init)
            log("audio header \(audioHeader.map { "\($0.channels) ch \($0.sampleRate) Hz \($0.samplesPerFrame)" } ?? "missing")")
            log("STREAMINFO: \(stats.videoProfiles)")
            try? await sendData(Takion.envelope(.streamInfoAck), channel: 9)
            try? await sendData(Takion.controllerConnection, channel: 1)
            try? await sendData(Takion.micStreamInfo, channel: 1)
            gotStreamInfo = true
        case .disconnect:
            let reason = fields.bytes(10).flatMap(Protobuf.decode)?.bytes(1).map { String(decoding: $0, as: UTF8.self) } ?? "unknown"
            log("console DISCONNECT: \(reason)")
            phase = .ended(reason == "Server shutting down" ? "The console went to rest mode" : "The console ended the session (\(reason))")
        case .connectionQuality:
            // RTT is field 5, a double (fixed64). transport.md 6.8.
            if let q = fields.bytes(17).flatMap(Protobuf.decode) {
                for f in q where f.number == 5 { if case .fixed64(let bits) = f.value { stats.rttMs = Double(bitPattern: bits) } }
                if let target = q.varint(1) { stats.consoleTargetKbps = Int(clamping: target) }
            }
        default:
            log("message kind \(kind)")
        }
    }

    // MARK: Send

    private func sendData(_ message: [UInt8], channel: UInt16) async throws { sender.sendData(message, channel: channel) }
    private func sendControl(_ chunk: Takion.Chunk, _ payload: [UInt8]) async throws { sender.sendControl(chunk, payload) }

    // MARK: Keyboard (S-019 5)

    /// The whole field after an edit (0x0023).
    public func setKeyboardText(_ text: String) async {
        guard sessionID != nil, text.utf8.count <= SessionMessages.Keyboard.maxTextBytes else { return }
        keyboardCounter &+= 1
        try? await sendCtrl(.keyboardSetText, SessionMessages.Keyboard.setText(counter: keyboardCounter, text))
    }

    /// Done (accept) or Cancel (0x0025).
    public func closeKeyboard(accept: Bool) async {
        guard sessionID != nil else { return }
        try? await sendCtrl(.keyboardClose, SessionMessages.Keyboard.close(accept: accept))
    }

    // MARK: Microphone (S-019 4)

    private var micConnected = false

    /// Connects the mic on first use (ctrl 0x0030, once per session), then mutes or unmutes it (0x0036).
    public func setMicMuted(_ muted: Bool) async {
        guard sessionID != nil else { return }
        if !micConnected {
            micConnected = true  // before the await: a second call mustn't connect again
            try? await sendCtrl(.micConnect, [0x00, 0x00])
        }
        try? await sendCtrl(.micToggle, Microphone.toggle(muted: muted))
    }

    /// One 40-byte Opus frame. Straight to the sender, like input.
    public nonisolated func sendMicFrame(_ frame: [UInt8]) { sender.sendMic(frame) }

    /// Input goes straight to the sender, never through this actor (it's busy with incoming video).
    public nonisolated func send(_ state: ControllerState) async { await sender.send(state) }

    /// Heartbeat 1 s, congestion 200 ms, input 200 ms, DATA resend 200 ms (25×), stats publish 1 s. transport.md 5.4, 9.
    private func timers() async {
        var tick = 0
        var lastVideo = 0
        var lastLost = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            tick += 1
            sender.resendUnacked()
            guard remote != nil else { continue }
            if launch.sendInputState { sender.sendInputState() }
            let media = stats.videoPackets + stats.audioPackets
            // Dynamic bitrate on: honest loss, so the console lowers its bitrate itself. Off: report none,
            // so it holds the chosen one. next-phase-answers.md 1.1, transport.md 8.
            let lost = assembler.unitsLost - lastLost
            if launch.sendCongestion { sender.sendCongestion(received: media - lastVideo, lost: launch.reportLoss ? lost : 0) }
            lastVideo = media
            lastLost = assembler.unitsLost
            if tick % 5 == 0 {
                log("tick: unacked \(sender.unackedCount), video \(stats.videoPackets), audio \(stats.audioPackets), frames \(stats.framesAssembled) lost \(stats.framesLost) rtt \(stats.rttMs), receive busy \(busy.components.attoseconds / 1_000_000_000_000_000 + busy.components.seconds * 1000) ms/s")
                busy = .zero
                try? await sendData(Takion.envelope(.heartbeat), channel: 1)
                let seconds = Double((ContinuousClock.now - rateStart).components.seconds) + Double((ContinuousClock.now - rateStart).components.attoseconds) / 1e18
                if seconds > 0 { stats.bitrateKbps = Int(Double(rateBytes) * 8 / 1000 / seconds) }
                rateBytes = 0
                rateStart = .now
                publish()
            }
        }
    }

    // MARK: MAC check (crypto.md 4.2-4.3)

    private func verifyMAC(_ p: [UInt8], type: UInt8) -> Bool {
        guard [0, 2, 3, 5].contains(type), let remote, let offsets = Takion.fieldOffsets(type),
              p.count >= offsets.keyPosition + 4 else { return true }
        let low = readBE32(p, offsets.keyPosition)
        let position = extend(low)
        var zeroed = p
        zeroed.replaceSubrange(offsets.mac..<offsets.mac + 4, with: [0, 0, 0, 0])
        if type == 0 || type == 5 { zeroed.replaceSubrange(offsets.keyPosition..<offsets.keyPosition + 4, with: [0, 0, 0, 0]) }
        guard remote.mac(zeroed, at: position) == Array(p[offsets.mac..<offsets.mac + 4]) else { return false }
        remotePosition = position
        return true
    }

    /// Extend a 32-bit key position to 64 bits with serial-number arithmetic. crypto.md 4.3.
    private func extend(_ low: UInt32) -> UInt64 {
        let lastLow = UInt32(truncatingIfNeeded: remotePosition)
        var high = remotePosition >> 32
        let delta = Int32(bitPattern: low &- lastLow)
        if delta > 0, low < lastLow { high += 1 } else if delta < 0, low > lastLow, high > 0 { high -= 1 }
        return high << 32 | UInt64(low)
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? RegistrationError { return e.message }
        if error is TimeoutError { return "The console stopped answering." }
        return "Couldn't connect (\(error))."
    }
}
