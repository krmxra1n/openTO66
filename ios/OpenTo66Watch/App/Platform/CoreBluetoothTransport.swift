import CoreBluetooth
import Foundation
import OpenTo66WatchCore

enum BluetoothAvailability: Sendable, Equatable {
    case unknown, ready, unauthorized, poweredOff, unsupported
}

/// CoreBluetooth ile Smart Access taşıması. Yalnızca cevaplı yazma ve bildirim
/// kullanır; hiçbir yazmayı tekrarlamaz.
///
/// CoreBluetooth geri çağrıları ve tüm değişken durum `queue` üzerindedir.
final class CoreBluetoothTransport: NSObject, BleTransport, @unchecked Sendable {
    let linkState = StateBox(BleLinkState.disconnected)
    let availability = StateBox(BluetoothAvailability.unknown)

    private struct Identifiers {
        let service: CBUUID
        let characteristics: [SmartAccessChar: CBUUID]

        init(_ car: CarBluetooth) {
            service = CBUUID(string: car.service)
            characteristics = Dictionary(uniqueKeysWithValues: SmartAccessChar.allCases.map {
                ($0, CBUUID(string: car.characteristic($0)))
            })
        }
    }

    private final class Scan {
        let prefix: String
        let continuation: AsyncThrowingStream<BleScanResult, Error>.Continuation
        var ended = false

        init(prefix: String, continuation: AsyncThrowingStream<BleScanResult, Error>.Continuation) {
            self.prefix = prefix
            self.continuation = continuation
        }
    }

    private struct Channel {
        let stream: AsyncStream<Bytes>
        let sink: AsyncStream<Bytes>.Continuation
    }

    private let queue = DispatchQueue(label: "dev.opento66.watch.ble")
    private var central: CBCentralManager?
    private var activeScan: Scan?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    /// Bağlanılan aracın kimlikleri; servis keşfiyle gelir, bağlantıyla gider.
    private var identifiers: Identifiers?
    private var characteristics: [SmartAccessChar: CBCharacteristic] = [:]
    /// Bağlantı başında açılır: abonelik onayından hemen sonra gelen bildirim kaybolmaz.
    private var channels: [SmartAccessChar: Channel] = [:]

    private var connectWaiter: Deferred<Void>?
    private var servicesWaiter: Deferred<Void>?
    private var notifyWaiters: [SmartAccessChar: (enables: Bool, waiter: Deferred<Void>)] = [:]
    private var writeWaiter: Deferred<Void>?

    /// Merkezi başlatır; izin sorulmamışsa sistem izin penceresini açar.
    func prepare() {
        queue.async {
            guard self.central == nil else { return }
            self.central = CBCentralManager(
                delegate: self, queue: self.queue, options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
    }

    // MARK: - BleTransport

    func scan(devicePrefix: String) -> AsyncThrowingStream<BleScanResult, Error> {
        AsyncThrowingStream { continuation in
            let scan = Scan(prefix: devicePrefix, continuation: continuation)
            let starter = Task {
                do {
                    try await self.waitUntilReady()
                    self.queue.async { self.begin(scan) }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                starter.cancel()
                self.queue.async { self.end(scan) }
            }
        }
    }

    func connect(deviceId: String, timeoutMs: Int?) async throws {
        try await waitUntilReady()
        let waiter = Deferred<Void>()
        try queue.sync {
            closeConnection(.transport("Yeni bağlantı nedeniyle kapatıldı."))
            guard let central, let id = UUID(uuidString: deviceId),
                  let target = discovered[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
            else { throw BleProtocolError.transport("Araç yeniden taranmalı.") }
            if let activeScan { end(activeScan) }
            for characteristic in SmartAccessChar.allCases {
                let (stream, sink) = AsyncStream.makeStream(of: Bytes.self)
                channels[characteristic] = Channel(stream: stream, sink: sink)
            }
            connectWaiter = waiter
            peripheral = target
            target.delegate = self
            linkState.set(.connecting)
            central.connect(target, options: nil)
        }
        do {
            if let timeoutMs {
                try await wait(waiter, timeoutMs, "Bağlantı zaman aşımı.")
            } else {
                // İstek sistemde açık kalır; araç menzile girince arka planda da tamamlanır.
                try await waiter.value()
            }
        } catch {
            // CoreBluetooth bağlantı isteği kendiliğinden bitmez; açıkça iptal edilir.
            queue.sync { closeConnection(.transport("Bağlantı kurulamadı.")) }
            throw error
        }
    }

    func discoverServices(_ car: CarBluetooth) async throws {
        let waiter = Deferred<Void>()
        try queue.sync {
            let target = try connectedPeripheral()
            let wanted = Identifiers(car)
            identifiers = wanted
            servicesWaiter = waiter
            target.discoverServices([wanted.service])
        }
        try await wait(waiter, 10_000, "GATT servis keşfi zaman aşımı.")
    }

    func requestMtu(_ mtu: Int) async throws -> Int {
        try queue.sync {
            let target = try connectedPeripheral()
            return BleGatt.packetLimit(
                requested: mtu,
                maxWithResponse: target.maximumWriteValueLength(for: .withResponse),
                maxWithoutResponse: target.maximumWriteValueLength(for: .withoutResponse)
            )
        }
    }

    func subscribe(_ characteristic: SmartAccessChar, timeoutMs: Int) async throws -> AsyncStream<Bytes> {
        let waiter = Deferred<Void>()
        let stream: AsyncStream<Bytes> = try queue.sync {
            let (target, handle) = try resolve(characteristic)
            guard let channel = channels[characteristic] else {
                throw BleProtocolError.transport("BLE bağlantısı yok.")
            }
            notifyWaiters[characteristic] = (true, waiter)
            target.setNotifyValue(true, for: handle)
            return channel.stream
        }
        do {
            try await withTimeout(milliseconds: timeoutMs) { try await waiter.value() }
        } catch is OperationTimeout {
            throw BleProtocolError.pairingPending
        }
        return stream
    }

    func setNotifying(_ characteristic: SmartAccessChar, _ enabled: Bool) async throws {
        let waiter = Deferred<Void>()
        try queue.sync {
            let (target, handle) = try resolve(characteristic)
            guard handle.isNotifying != enabled else {
                waiter.succeed(())
                return
            }
            notifyWaiters[characteristic] = (enabled, waiter)
            target.setNotifyValue(enabled, for: handle)
        }
        try await wait(waiter, 2_000, "Bildirim değiştirilemedi.")
    }

    func writeRequest(_ characteristic: SmartAccessChar, _ value: Bytes) async throws {
        let waiter = Deferred<Void>()
        try queue.sync {
            let (target, handle) = try resolve(characteristic)
            guard writeWaiter == nil else { throw BleProtocolError.transport("Önceki GATT yazması bitmedi.") }
            writeWaiter = waiter
            target.writeValue(Data(value), for: handle, type: .withResponse)
        }
        do {
            try await wait(waiter, 6_000, "GATT yazma zaman aşımı.")
        } catch {
            // Yanıtı bilinmeyen yazmadan sonra bağlantı kullanılamaz: geç gelen
            // onay bir sonraki yazmaya sayılabilirdi.
            queue.sync {
                if writeWaiter === waiter { closeConnection(.transport("GATT yazma tamamlanmadı.")) }
            }
            throw error
        }
    }

    func disconnect() async {
        queue.sync { closeConnection(.transport("Bağlantı kapatıldı.")) }
    }

    // MARK: - Yardımcılar (`queue` üzerinde)

    private func begin(_ scan: Scan) {
        guard !scan.ended else { return }
        if let activeScan { end(activeScan) }
        activeScan = scan
        // Ad çoğu zaman tarama yanıtında gelir; ilk pakette olmayabilir.
        central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    private func end(_ scan: Scan) {
        guard !scan.ended else { return }
        scan.ended = true
        scan.continuation.finish()
        guard activeScan === scan else { return }
        activeScan = nil
        if central?.state == .poweredOn { central?.stopScan() }
    }

    private func connectedPeripheral() throws -> CBPeripheral {
        guard let peripheral, linkState.value == .connected else {
            throw BleProtocolError.transport("BLE bağlantısı hazır değil.")
        }
        return peripheral
    }

    private func resolve(_ characteristic: SmartAccessChar) throws -> (CBPeripheral, CBCharacteristic) {
        let target = try connectedPeripheral()
        guard let handle = characteristics[characteristic] else {
            throw BleProtocolError.transport("Smart Access karakteristiği bulunamadı.", retryable: false)
        }
        return (target, handle)
    }

    private func closeConnection(_ error: BleProtocolError) {
        connectWaiter?.fail(error)
        servicesWaiter?.fail(error)
        writeWaiter?.fail(error)
        for pending in notifyWaiters.values { pending.waiter.fail(error) }
        connectWaiter = nil
        servicesWaiter = nil
        writeWaiter = nil
        notifyWaiters.removeAll()
        for channel in channels.values { channel.sink.finish() }
        channels.removeAll()
        characteristics.removeAll()
        identifiers = nil
        if let peripheral {
            self.peripheral = nil
            peripheral.delegate = nil
            if central?.state == .poweredOn { central?.cancelPeripheralConnection(peripheral) }
        }
        linkState.set(.disconnected)
    }

    // MARK: - Yardımcılar (`queue` dışında)

    private func wait(_ waiter: Deferred<Void>, _ milliseconds: Int, _ timeoutMessage: String) async throws {
        do {
            try await withTimeout(milliseconds: milliseconds) { try await waiter.value() }
        } catch is OperationTimeout {
            throw BleProtocolError.transport(timeoutMessage)
        }
    }

    private func waitUntilReady() async throws {
        prepare()
        let states = availability.stream()
        do {
            try await withTimeout(milliseconds: 10_000) {
                for await state in states {
                    switch state {
                    case .unknown: continue
                    case .ready: return
                    case .unauthorized:
                        throw BleProtocolError.transport("Bluetooth izni verilmedi.", retryable: false)
                    case .poweredOff:
                        throw BleProtocolError.transport("Bluetooth kapalı.", retryable: false)
                    case .unsupported:
                        throw BleProtocolError.transport("Bu cihazda Bluetooth yok.", retryable: false)
                    }
                }
                throw CancellationError()
            }
        } catch is OperationTimeout {
            throw BleProtocolError.transport("Bluetooth hazır değil.", retryable: false)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension CoreBluetoothTransport: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: availability.set(.ready)
        case .poweredOff: availability.set(.poweredOff)
        case .unauthorized: availability.set(.unauthorized)
        case .unsupported: availability.set(.unsupported)
        case .unknown, .resetting: availability.set(.unknown)
        @unknown default: availability.set(.unknown)
        }
        guard central.state != .poweredOn else { return }
        discovered.removeAll()
        if let scan = activeScan {
            scan.continuation.finish(throwing: BleProtocolError.transport("Bluetooth kapandı.", retryable: false))
            end(scan)
        }
        if peripheral != nil { closeConnection(.transport("Bluetooth kapandı.", retryable: false)) }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard let scan = activeScan else { return }
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard let name = [advertised, peripheral.name].compactMap({ $0 })
            .first(where: { BleGatt.matchesDeviceName($0, prefix: scan.prefix) })
        else { return }
        // CoreBluetooth çevre birimini tutmaz; bağlanana kadar başvuru saklanır.
        discovered[peripheral.identifier] = peripheral
        scan.continuation.yield(
            BleScanResult(deviceId: peripheral.identifier.uuidString, name: name, rssi: RSSI.intValue)
        )
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        linkState.set(.connected)
        connectWaiter?.succeed(())
        connectWaiter = nil
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        closeConnection(Self.reason(error) ?? .transport("Araca bağlanılamadı."))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Bağlanırken gelen kopma, iptal edilen önceki bağlantıya aittir.
        guard peripheral === self.peripheral, linkState.value == .connected else { return }
        closeConnection(Self.reason(error) ?? .transport("Bağlantı koptu."))
    }

    /// Araç eşleşme kaydını sildiyse sistem her denemede bu hatayı verir.
    private static func reason(_ error: Error?) -> BleProtocolError? {
        (error as? CBError)?.code == .peerRemovedPairingInformation ? .pairingLost : nil
    }
}

// MARK: - CBPeripheralDelegate

extension CoreBluetoothTransport: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        if error != nil {
            servicesWaiter?.fail(BleProtocolError.transport("GATT servis keşfi başarısız."))
            return
        }
        guard let identifiers,
              let service = peripheral.services?.first(where: { $0.uuid == identifiers.service })
        else {
            failMissingService()
            return
        }
        peripheral.discoverCharacteristics(Array(identifiers.characteristics.values), for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        guard peripheral === self.peripheral, let identifiers, service.uuid == identifiers.service else { return }
        if error != nil {
            servicesWaiter?.fail(BleProtocolError.transport("GATT servis keşfi başarısız."))
            return
        }
        for (type, uuid) in identifiers.characteristics {
            characteristics[type] = service.characteristics?.first { $0.uuid == uuid }
        }
        guard characteristics.count == identifiers.characteristics.count else {
            failMissingService()
            return
        }
        servicesWaiter?.succeed(())
        servicesWaiter = nil
    }

    private func failMissingService() {
        servicesWaiter?.fail(BleProtocolError.transport(
            "Smart Access GATT servisi/karakteristikleri bulunamadı.", retryable: false
        ))
        servicesWaiter = nil
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral, let type = kind(of: characteristic),
              let pending = notifyWaiters.removeValue(forKey: type)
        else { return }
        if error == nil, characteristic.isNotifying == pending.enables {
            pending.waiter.succeed(())
        } else {
            pending.waiter.fail(BleProtocolError.transport("Bildirim aboneliği değiştirilemedi."))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, let waiter = writeWaiter else { return }
        writeWaiter = nil
        if error == nil {
            waiter.succeed(())
        } else {
            waiter.fail(BleProtocolError.transport("GATT yazma başarısız."))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, error == nil,
              let type = kind(of: characteristic), let value = characteristic.value
        else { return }
        channels[type]?.sink.yield(Bytes(value))
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === self.peripheral, let identifiers,
              invalidatedServices.contains(where: { $0.uuid == identifiers.service })
        else { return }
        closeConnection(.transport("Araç servisleri değişti; yeniden bağlanın."))
    }

    private func kind(of characteristic: CBCharacteristic) -> SmartAccessChar? {
        identifiers?.characteristics.first { $0.value == characteristic.uuid }?.key
    }
}
