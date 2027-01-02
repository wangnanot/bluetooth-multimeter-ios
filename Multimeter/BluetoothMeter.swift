import CoreBluetooth
import Foundation

/// A single iPhone central, with a separate delegate and characteristic pair per peripheral.
/// The manager is created only after the user chooses Search.
final class BluetoothMeter: NSObject, CBCentralManagerDelegate {
  fileprivate let service = CBUUID(string: MeterProtocol.service)
  fileprivate let notify = CBUUID(string: MeterProtocol.notify)
  fileprivate let control = CBUUID(string: MeterProtocol.control)
  private var central: CBCentralManager?
  private var scanner: BluetoothChannel?
  private var found: [UUID: CBPeripheral] = [:]
  private var links: [UUID: BluetoothChannel] = [:]
  private var disconnecting: Set<UUID> = []

  func makeRadio() -> Radio { BluetoothChannel(self) }

  fileprivate func scan(for channel: BluetoothChannel) {
    guard scanner == nil, links.count < MeterHub.limit else {
      channel.event?(.disconnected("无法继续添加万用表"))
      return
    }
    scanner = channel
    if let central { centralManagerDidUpdateState(central) }
    else { central = CBCentralManager(delegate: self, queue: .main) }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    let message: String
    switch central.state {
    case .poweredOn:
      if scanner != nil { central.scanForPeripherals(withServices: [service]) }
      return
    case .unauthorized: message = "请在系统设置中允许万用表使用蓝牙"
    case .poweredOff: message = "蓝牙已关闭，请先开启蓝牙"
    case .unsupported: message = "此设备不支持低功耗蓝牙"
    case .resetting: message = "蓝牙正在重置，请稍后重试"
    case .unknown: return
    @unknown default: message = "蓝牙暂不可用"
    }
    scanner?.event?(.disconnected(message))
    for channel in Array(links.values) { channel.event?(.disconnected(message)) }
    disconnecting.removeAll()
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    let id = peripheral.identifier
    guard let scanner, links[id] == nil, !disconnecting.contains(id) else { return }
    found[id] = peripheral
    let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "蓝牙万用表"
    scanner.event?(.found(Nearby(id: id, name: name, rssi: RSSI.intValue)))
  }

  private func endScan() {
    if central?.isScanning == true { central?.stopScan() }
    scanner = nil
    found.removeAll()
  }

  fileprivate func connect(_ id: UUID, channel: BluetoothChannel) {
    guard channel === scanner, let peripheral = found[id], let central,
      central.state == .poweredOn, links[id] == nil, !disconnecting.contains(id),
      links.count < MeterHub.limit else {
      channel.event?(.disconnected("设备不可用，请重新搜索"))
      return
    }
    endScan()
    links[id] = channel
    channel.device = peripheral
    peripheral.delegate = channel
    central.connect(peripheral)
  }

  fileprivate func cancel(_ channel: BluetoothChannel) {
    if scanner === channel { endScan() }
    guard let device = channel.device, links[device.identifier] === channel else { return }
    links.removeValue(forKey: device.identifier)
    device.delegate = nil
    if central?.state == .poweredOn, device.state != .disconnected {
      // Do not reuse a CBPeripheral until Core Bluetooth finishes cancellation.
      disconnecting.insert(device.identifier)
      central?.cancelPeripheralConnection(device)
    }
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard links[peripheral.identifier]?.device === peripheral else {
      central.cancelPeripheralConnection(peripheral)
      return
    }
    peripheral.discoverServices([service])
  }

  private func ended(_ peripheral: CBPeripheral, _ message: String) {
    disconnecting.remove(peripheral.identifier)
    guard let link = links[peripheral.identifier], link.device === peripheral else { return }
    link.event?(.disconnected(message))
  }
  func centralManager(
    _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
  ) {
    ended(peripheral, "未能连接万用表，请重试")
  }
  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    ended(peripheral, "蓝牙连接已断开，请重新连接")
  }
}

private final class BluetoothChannel: NSObject, Radio, CBPeripheralDelegate {
  private unowned let owner: BluetoothMeter
  var device: CBPeripheral?
  private var writer: CBCharacteristic?
  private var stream: CBCharacteristic?
  var event: ((RadioEvent) -> Void)?

  init(_ owner: BluetoothMeter) { self.owner = owner }
  func scan() { owner.scan(for: self) }
  func connect(_ id: UUID) { owner.connect(id, channel: self) }
  func disconnect() {
    owner.cancel(self)
    device = nil
    writer = nil
    stream = nil
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard peripheral === device else { return }
    guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == owner.service }) else {
      event?(.disconnected("没有找到兼容的测量服务"))
      return
    }
    peripheral.discoverCharacteristics([owner.notify, owner.control], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard peripheral === device, service.uuid == owner.service else { return }
    guard error == nil, let list = service.characteristics,
      let reader = list.first(where: { $0.uuid == owner.notify && $0.properties.contains(.notify) })
    else {
      event?(.disconnected("设备不支持读数通知"))
      return
    }
    stream = reader
    writer = list.first(where: { $0.uuid == owner.control && $0.properties.contains(.write) })
    peripheral.setNotifyValue(true, for: reader)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard peripheral === device, characteristic === stream else { return }
    guard error == nil && characteristic.isNotifying else {
      event?(.disconnected("订阅读数失败"))
      return
    }
    event?(.connected(peripheral.name ?? "蓝牙万用表", writable: writer != nil))
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard peripheral === device, characteristic === stream, error == nil,
      let data = characteristic.value else { return }
    event?(.bytes(data))
  }

  func set(_ data: Data) {
    guard let device, let writer, device.state == .connected else {
      event?(.writeFailed)
      return
    }
    device.writeValue(data, for: writer, type: .withResponse)
  }
  func peripheral(
    _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard peripheral === device, characteristic === writer, error != nil else { return }
    event?(.writeFailed)
  }
}
