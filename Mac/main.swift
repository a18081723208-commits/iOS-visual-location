import Foundation
import Network
import CryptoKit

func deviceIdentifier(_ input: String) -> String {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let suffix = "(UDID)"
    guard value.hasSuffix(suffix) else { return value }
    return String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
}

let targets = CommandLine.arguments.dropFirst().map(deviceIdentifier)
let loopback = targets == ["--loopback"]
let queue = DispatchQueue(label: "track.serial")

func pairingKey(for id: String) throws -> SymmetricKey {
    let files = FileManager.default
    let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: dir, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
    defer { try? files.removeItem(at:dir) }
    let file = dir.appendingPathComponent("pair")
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
    task.arguments = ["devicectl","device","copy","from","--device",id,
                      "--domain-type","appDataContainer","--domain-identifier",
                      ProcessInfo.processInfo.environment["TRACK_BUNDLE_ID"] ?? "com.tean.iphoneTrack.HelloWorld",
                      "--source","Documents/TrackPairing.bin","--destination",file.path,"--timeout","12"]
    task.standardOutput = FileHandle.nullDevice
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    let data = try Data(contentsOf:file)
    guard data.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
    return SymmetricKey(data:data)
}

final class Session {
    let device: String
    let key: SymmetricKey
    let demo: Bool
    init(_ device: String, key: SymmetricKey, demo: Bool) {
        self.device = device
        self.key = key
        self.demo = demo
    }
    func command(_ args: [String]) -> [String] {
        ["devicectl","device","simulate","location"] + args + ["--device",device,"--timeout","12"]
    }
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
        task.arguments = command(args)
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

}

// A network packet never selects its target. Only the verified key determines it.
func route(_ data: Data, among sessions: [Session]) -> (Session, Packet)? {
    for session in sessions {
        if let request = try? Packet.open(data,session.key) { return (session,request) }
    }
    return nil
}

let key = SymmetricKey(size:.bits128)
let rehearsal = Session("demo", key:key, demo:true)
if targets == ["--test"] {
    let a = Session("A",key:SymmetricKey(size:.bits256),demo:true)
    let b = Session("B",key:SymmetricKey(size:.bits256),demo:true)
    for session in [a,b] {
        for action in ["set","clear","status"] {
            let packet = Packet(action:action,latitude:31,longitude:121)
            let data = try packet.seal(session.key)
            let (owner, decoded) = route(data,among:[b,a])!
            precondition(owner === session)
            if let args = decoded.arguments {
                precondition(owner.command(args).suffix(4).elementsEqual(["--device",session.device,"--timeout","12"]))
            }
            _ = owner.execute(decoded)
        }
        if session === a { precondition(b.last == "尚未执行") }
    }
    let foreign = try Packet(action:"clear").seal(key)
    precondition(route(foreign,among:[a,b]) == nil)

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
    precondition(a.execute(ping).contains("在线") && a.execute(ping).contains("重复"))
    print("PASS")
    exit(0)
}

var sessions = [Session]()
if loopback || targets == ["--demo"] {
    sessions = [rehearsal]
} else {
    for id in targets {
        guard id.range(of:"^[0-9a-fA-F-]{20,40}$",options:.regularExpression) != nil else {
            print("请使用真机 UDID"); exit(1)
        }
        do {
            let local = try pairingKey(for:id)
            guard !sessions.contains(where: { $0.key == local || $0.device == id }) else {
                print("设备或配对密钥重复，停止启动"); exit(1)
            }
            sessions.append(Session(id,key:local,demo:false))
            print("已绑定",id)
        } catch { print("跳过",id,"请解锁、打开新版 App 并核对 Bundle ID，再重启服务",error) }
    }
}
guard !sessions.isEmpty else { print("没有已配对的设备"); exit(1) }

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
        if sessions.first === rehearsal {
            print("演练密钥：", key.withUnsafeBytes { Data($0).base64EncodedString() })
        }
        print("已就绪。恢复请按设备输入以下命令之一：")
        for session in sessions { print("clear",session.device) }
    case .failed(let error): print(error); exit(1)
    default: break
    }
}
listener.newConnectionHandler = { connection in
    connection.start(queue: queue)
    queue.asyncAfter(deadline: .now()+20) { connection.cancel() }
    connection.receiveMessage { data,_,_,_ in
        guard let data, data.count < 2048, let (session,req) = route(data,among:sessions) else {
            connection.cancel()
            return
        }
        let result = session.execute(req)
        print(session.device, req.action, result)
        let reply = Packet(id:req.id,action:"reply",message:result)
        connection.send(content:try? reply.seal(session.key), completion:.contentProcessed { _ in connection.cancel() })
    }
}
listener.start(queue:queue)
DispatchQueue.global().async {
    while let line = readLine() {
        queue.async {
            guard let session = sessions.first(where: {
                line == "clear " + $0.device || (sessions.count == 1 && line == "clear")
            }) else { print("请输入 clear 和对应的设备编号"); return }
            print(session.device,session.execute(Packet(action:"clear")))
        }
    }
}
dispatchMain()
