import Foundation
import Network
import CryptoKit

func deviceIdentifier(_ input: String) -> String {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let suffix = "(UDID)"
    guard value.hasSuffix(suffix) else { return value }
    return String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
}

let device = deviceIdentifier(CommandLine.arguments.dropFirst().first ?? "--demo")
let loopback = device == "--loopback"
let demo = device == "--demo" || loopback
let key = SymmetricKey(size: .bits128)
let queue = DispatchQueue(label: "track.serial")
var seen = [UUID: Date]()
var last = "尚未执行"

func execute(_ request: Packet) -> String {
    guard request.message == nil, abs(request.time.timeIntervalSinceNow) < 30 else { return "请求过期，请同步时间" }
    seen = seen.filter { $0.value.timeIntervalSinceNow > -65 }
    guard seen[request.id] == nil else { return "重复请求，已忽略" }
    seen[request.id] = Date()
    if request.action == "status" { return "服务在线 · " + last }
    guard let args = request.arguments else { return "坐标或操作无效" }
    if demo { last = "演练成功，未修改定位"; return last }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    task.arguments = ["devicectl","device","simulate","location"] + args + ["--device",device,"--timeout","12"]
    task.standardOutput = FileHandle.nullDevice
    do {
        try task.run()
        task.waitUntilExit()
        last = task.terminationStatus == 0
            ? (request.action == "clear" ? "已执行清除，请核实真实位置" : "已执行设置，请在地图中核实")
            : "命令失败，请查看 Mac 终端并核实位置"
    } catch { last = "无法启动 xcrun" }
    return last
}

if device == "--test" {
    precondition(deviceIdentifier("  00008150-1234567890ABCDEF (UDID)  ") == "00008150-1234567890ABCDEF")
    precondition(deviceIdentifier("iPhone (Work)") == "iPhone (Work)")
    let p = Packet(action:"set",latitude:31,longitude:121)
    let encrypted = try p.seal(key)
    let decoded = try Packet.open(encrypted,key)
    precondition(decoded.id == p.id && decoded.arguments?.first == "coordinate")
    precondition((try? Packet.open(encrypted, SymmetricKey(size:.bits128))) == nil)
    precondition(Packet(action:"set",latitude:91,longitude:0).arguments == nil)
    precondition(Packet(action:"clear").arguments == ["clear"])
    let ping = Packet(action:"status")
    precondition(execute(ping).contains("在线") && execute(ping).contains("重复"))
    print("PASS")
    exit(0)
}

let listener = try NWListener(using: .udp, on: 48621)
listener.stateUpdateHandler = { state in
    switch state {
    case .ready:
        if loopback {
            let client = NWConnection(host:"127.0.0.1",port:48621,using:.udp)
            let request = Packet(action:"set",latitude:31,longitude:121)
            client.start(queue:queue)
            client.send(content:try! request.seal(key),completion:.contentProcessed { _ in })
            client.receiveMessage { data,_,_,_ in
                guard let data, let reply = try? Packet.open(data,key),
                      reply.id == request.id, reply.message == "演练成功，未修改定位" else { exit(1) }
                print("Loopback PASS")
                client.cancel()
                exit(0)
            }
            queue.asyncAfter(deadline:.now()+5) { exit(1) }
            return
        }
        print(demo ? "演练模式" : "目标设备：\(device)")
        print("会话密钥：", key.withUnsafeBytes { Data($0).base64EncodedString() })
        print("输入 clear 并回车恢复定位。退出前请先核实已恢复。")
    case .failed(let error): print(error); exit(1)
    default: break
    }
}
listener.newConnectionHandler = { connection in
    connection.start(queue: queue)
    queue.asyncAfter(deadline: .now()+20) { connection.cancel() }
    connection.receiveMessage { data,_,_,_ in
        guard let data, data.count < 2048, let req = try? Packet.open(data,key) else {
            connection.cancel()
            return
        }
        let result = execute(req)
        print(req.action, result)
        let reply = Packet(id:req.id,action:"reply",message:result)
        connection.send(content:try? reply.seal(key), completion:.contentProcessed { _ in connection.cancel() })
    }
}
listener.start(queue:queue)
DispatchQueue.global().async {
    while let line = readLine() {
        if line == "clear" { queue.async { print(execute(Packet(action:"clear"))) } }
    }
}
dispatchMain()
