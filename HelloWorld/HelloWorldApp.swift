import SwiftUI
import MapKit
import Network
import CryptoKit

@main
struct HelloWorldApp: App {
    var body: some Scene { WindowGroup { LocationView() } }
}

final class Bridge: ObservableObject {
    @Published var host = ""
    // The paired Mac reads this installation's random key via the app container.
    private let installationKey: SymmetricKey? = {
        var url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackPairing.bin")
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                let data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
                try data.write(to: url, options: [.atomic, .completeFileProtection])
            }
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try url.setResourceValues(flags)
            let bytes = try Data(contentsOf: url)
            return bytes.count == 32 ? SymmetricKey(data: bytes) : nil
        } catch { return nil }
    }()
    @Published var demo = false
    @Published var secret = ""
    @Published var status = "请先连接 Mac"
    @Published var busy = false
    private var current: NWConnection?

    func send(_ packet: Packet) {
        guard !busy else { return }
        let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ip = IPv4Address(address) else { status = "请检查 Mac IPv4 地址"; return }
        let key: SymmetricKey
        if demo {
            guard let bytes = Data(base64Encoded:secret.trimmingCharacters(in:.whitespacesAndNewlines)),
                  bytes.count == 16 else { status = "请检查演练密钥"; return }
            key = SymmetricKey(data:bytes)
        } else {
            guard let local = installationKey else { status = "无法读取本机配对文件"; return }
            key = local
        }
        guard let body = try? packet.seal(key) else { status = "无法加密请求"; return }
        let link = NWConnection(host:.ipv4(ip),port:48621,using:.udp)
        current = link
        busy = true
        status = "正在联系 Mac…"
        func finish(_ text: String) {
            guard self.current === link else { return }
            self.current = nil
            link.cancel()
            self.busy = false
            self.status = text
        }
        link.start(queue:.main)
        link.send(content:body,completion:.contentProcessed { error in
            if error != nil { finish("发送失败，请检查网络") }
        })
        link.receiveMessage { data,_,_,_ in
            guard let data, let response = try? Packet.open(data,key),
                  response.id == packet.id, response.action == "reply", let message = response.message else {
                finish("未收到有效回执，请核实位置")
                return
            }
            finish(message)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+17) { finish("状态未知，请检查 Mac 配对与网络") }
    }
}

struct LocationView: View {
    @StateObject private var bridge = Bridge()
    @State private var point = CLLocationCoordinate2D(latitude:31.2304, longitude:121.4737)
    @State private var settings = false
    @State private var pending: Packet?
    @State private var locate = 0
    @State private var permissionAlert = false

    var body: some View {
        PickerMap(point:$point, locate:locate, denied:$permissionAlert)
            .ignoresSafeArea()
            .overlay(alignment:.topTrailing) {
                VStack(spacing:14) {
                    Button { settings = true } label: { Image(systemName:"desktopcomputer") }
                        .accessibilityLabel("连接 Mac")
                    Button { locate += 1 } label: { Image(systemName:"location.fill") }
                        .accessibilityLabel("显示当前位置")
                }
                .font(.title3).padding().background(.regularMaterial,in:Capsule()).padding()
            }
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:12) {
                    HStack {
                        Text("目标位置").font(.headline)
                        Spacer()
                        Text("点按地图或长按拖动标记").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(String(format:"%.6f, %.6f",point.latitude,point.longitude))
                        .font(.title3.monospacedDigit()).frame(maxWidth:.infinity,alignment:.leading)
                    Button(bridge.status) { settings = true }.font(.subheadline)
                    HStack {
                        Button("恢复真实定位") { bridge.send(Packet(action:"clear")) }.buttonStyle(.bordered)
                        Button {
                            pending = Packet(action:"set",latitude:point.latitude,longitude:point.longitude)
                        } label: { Text("确认").frame(maxWidth:.infinity) }.buttonStyle(.borderedProminent)
                    }.controlSize(.large).disabled(bridge.busy)
                }.padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:24)).padding(.horizontal)
            }
            .alert("确认更改定位至此处",isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),presenting:pending) { request in
                Button("取消",role:.cancel) {}
                Button("确认") {
                    var fresh = request
                    fresh.time = Date()
                    bridge.send(fresh)
                }
            }
            .alert("请在系统设置中允许定位，或直接点按地图选点",isPresented:$permissionAlert) { Button("知道了") {} }
            .sheet(isPresented:$settings) {
                NavigationStack {
                    Form {
                        Section("Mac 终端显示的连接信息") {
                            TextField("Mac IPv4 地址",text:$bridge.host).keyboardType(.decimalPad)
                            Toggle("仅演练", isOn:$bridge.demo)
                            if bridge.demo {
                                SecureField("演练密钥",text:$bridge.secret).textInputAutocapitalization(.never).autocorrectionDisabled()
                            }
                        }
                        Button("检查连接") { bridge.send(Packet(action:"status")) }.disabled(bridge.busy)
                        Text(bridge.status)
                        Text("请连接同一 Wi-Fi。先打开本机 App，再启动 Mac 服务。命令执行后，请在其他地图中核实位置。").font(.footnote)
                    }.navigationTitle("连接 Mac").toolbar { Button("完成") { settings = false } }
                }
            }
    }
}

struct PickerMap: UIViewRepresentable {
    @Binding var point: CLLocationCoordinate2D
    let locate: Int
    @Binding var denied: Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        let c = context.coordinator
        c.map = map
        map.delegate = c
        c.pin.coordinate = point
        map.addAnnotation(c.pin)
        map.setRegion(MKCoordinateRegion(center:point,latitudinalMeters:3500,longitudinalMeters:3500),animated:false)
        map.addGestureRecognizer(UITapGestureRecognizer(target:c,action:#selector(Coordinator.pick(_:))))
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        if c.parent.locate != locate {
            c.parent = self
            c.locateUser()
        }
    }

    class Coordinator: NSObject, MKMapViewDelegate, CLLocationManagerDelegate {
        var parent: PickerMap
        weak var map: MKMapView?
        let pin = MKPointAnnotation()
        let manager = CLLocationManager()
        var waiting = false
        init(_ parent: PickerMap) {
            self.parent = parent
            super.init()
            manager.delegate = self
        }

        func locateUser() {
            switch manager.authorizationStatus {
            case .notDetermined: waiting = true; manager.requestWhenInUseAuthorization()
            case .authorizedWhenInUse,.authorizedAlways:
                map?.showsUserLocation = true
                map?.setUserTrackingMode(.follow, animated:true)
            default: DispatchQueue.main.async { self.parent.denied = true }
            }
        }
        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            if waiting && manager.authorizationStatus != .notDetermined { waiting = false; locateUser() }
        }
        @objc func pick(_ tap: UITapGestureRecognizer) {
            guard let map else { return }
            let p = map.convert(tap.location(in:map),toCoordinateFrom:map)
            guard CLLocationCoordinate2DIsValid(p) else { return }
            pin.coordinate = p
            parent.point = p
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation === pin else { return nil }
            let view = MKMarkerAnnotationView(annotation:pin,reuseIdentifier:nil)
            view.isDraggable = true
            view.markerTintColor = .systemOrange
            return view
        }
        func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
            if newState == .ending || newState == .none { parent.point = pin.coordinate }
        }
    }
}
