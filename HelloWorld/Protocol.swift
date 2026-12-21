import Foundation
import CryptoKit
import Network

struct Packet: Codable {
    var id = UUID()
    var time = Date()
    var action: String
    var latitude: Double?
    var longitude: Double?
    var message: String?

    func seal(_ key: SymmetricKey) throws -> Data {
        try AES.GCM.seal(JSONEncoder().encode(self), using: key).combined!
    }

    static func open(_ data: Data, _ key: SymmetricKey) throws -> Packet {
        let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
        return try JSONDecoder().decode(Self.self, from: bytes)
    }

    var arguments: [String]? {
        switch action {
        case "clear": return ["clear"]
        case "set":
            guard let lat = latitude, let lon = longitude,
                  (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
            return ["coordinate", "--latitude", String(lat), "--longitude", String(lon)]
        default: return nil
        }
    }
}
