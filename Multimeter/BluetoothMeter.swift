import CoreBluetooth
import Foundation

final class BluetoothMeter: NSObject, Radio, CBCentralManagerDelegate, CBPeripheralDelegate {
  private let service = CBUUID(string: MeterProtocol.service)
  private let notify = CBUUID(string: MeterProtocol.notify)
  private let control = CBUUID(string: MeterProtocol.control)
  private var central: CBCentralManager?
  private var found: [UUID: CBPeripheral] = [:]
  private var active: CBPeripheral?
  private var writer: CBCharacteristic?
  private var searching = false
  var event: ((RadioEvent) -> Void)?

  func scan() {
    searching = true
    if let central {
      centralManagerDidUpdateState(central)
    } else {
      central = CBCentralManager(delegate: self, queue: .main)
    }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard active != nil || searching else { return }
    switch central.state {
    case .poweredOn:
      if searching { central.scanForPeripherals(withServices: [service]) }
    case .unauthorized: event?(.disconnected("请在系统设置中允许万用表使用蓝牙"))
    case .poweredOff: event?(.disconnected("蓝牙已关闭，请先开启蓝牙"))
    case .unsupported: event?(.disconnected("此设备不支持低功耗蓝牙"))
    case .resetting: event?(.disconnected("蓝牙正在重置，请稍后重试"))
    case .unknown: break
    @unknown default: event?(.disconnected("蓝牙暂不可用"))
    }
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    guard searching else { return }
    found[peripheral.identifier] = peripheral
    let name =
      advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "蓝牙万用表"
    event?(.found(Nearby(id: peripheral.identifier, name: name, rssi: RSSI.intValue)))
  }

  func connect(_ id: UUID) {
    guard let peripheral = found[id] else {
      event?(.disconnected("设备已离开，请重试"))
      return
    }
    searching = false
    central?.stopScan()
    active = peripheral
    peripheral.delegate = self
    central?.connect(peripheral)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard peripheral === active else { return }
    peripheral.discoverServices([service])
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard peripheral === active else { return }
    guard error == nil, let svc = peripheral.services?.first(where: { $0.uuid == service }) else {
      event?(.disconnected("没有找到兼容的测量服务"))
      return
    }
    peripheral.discoverCharacteristics([notify, control], for: svc)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard peripheral === active, service.uuid == self.service else { return }
    guard error == nil, let list = service.characteristics,
      let stream = list.first(where: { $0.uuid == notify && $0.properties.contains(.notify) })
    else {
      event?(.disconnected("设备不支持读数通知"))
      return
    }
    writer = list.first(where: { $0.uuid == control && $0.properties.contains(.write) })
    peripheral.setNotifyValue(true, for: stream)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard peripheral === active, characteristic.uuid == notify else { return }
    guard error == nil && characteristic.isNotifying else {
      event?(.disconnected("订阅读数失败"))
      return
    }
    event?(.connected(peripheral.name ?? "蓝牙万用表", writable: writer != nil))
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard peripheral === active, characteristic.uuid == notify, error == nil,
      let data = characteristic.value
    else { return }
    event?(.bytes(data))
  }

  func set(_ data: Data) {
    guard let active, let writer, active.state == .connected else {
      event?(.writeFailed)
      return
    }
    active.writeValue(data, for: writer, type: .withResponse)
  }
  func peripheral(
    _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    if peripheral === active, characteristic.uuid == control, error != nil { event?(.writeFailed) }
  }
  func centralManager(
    _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
  ) {
    if peripheral === active { event?(.disconnected("未能连接万用表，请重试")) }
  }
  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    if peripheral === active { event?(.disconnected("蓝牙连接已断开，请重新连接")) }
  }
  func disconnect() {
    searching = false
    if central?.isScanning == true { central?.stopScan() }
    let device = active
    active = nil
    writer = nil
    found.removeAll()
    device?.delegate = nil
    if let device, device.state != .disconnected { central?.cancelPeripheralConnection(device) }
  }
}
