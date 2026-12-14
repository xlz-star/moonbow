///|
test "仅列出可用且已启动的 iOS 模拟器，保留名称中的括号" {
  let output =
    #|{"devices": {
    #|  "com.apple.CoreSimulator.SimRuntime.iOS-18-5": [
    #|    {"state":"Booted","name":"iPhone (测试)","udid":"SIM-1","isAvailable":true},
    #|    {"state":"Shutdown","name":"iPad","udid":"SIM-2"},
    #|    {"state":"Booted","name":"已移除","udid":"SIM-3","isAvailable":false}
    #|  ],
    #|  "com.apple.CoreSimulator.SimRuntime.watchOS-11-5": [
    #|    {"state":"Booted","name":"Watch","udid":"SIM-4"}
    #|  ]
    #|}}
  assert_eq(ios_simulators(output), [("iPhone (测试)", "SIM-1")])
  assert_eq(ios_simulators("无法连接模拟器服务"), [])
}

///|
test "adb 只列出已授权设备，保留 TCP 端口" {
  let output = "List of devices attached\r\nemulator-5554\tdevice\r\nA\tunauthorized\r\nB\toffline\r\n192.168.1.10:5555 device\r\n"
  assert_eq(connected_ids(output, hdc=false).to_array(), [
    "emulator-5554", "192.168.1.10:5555",
  ])
}

///|
test "hdc 只读取连接状态列，跳过未授权和空设备列表" {
  let output = "A\tUSB\tConnected\tPhone\thdc\nB USB Offline Connected hdc\nC TCP Unauthorized\n127.0.0.1:5555   TCP   Connected   localhost  hdc\n"
  assert_eq(connected_ids(output, hdc=true).to_array(), ["A", "127.0.0.1:5555"])
  assert_eq(connected_ids("[Empty]\r\n", hdc=true).to_array(), [])
}
