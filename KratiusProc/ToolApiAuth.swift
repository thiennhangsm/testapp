import CryptoKit
import Foundation

/// HMAC auth for `kratius.online` Maker endpoints (matches UAG / Kratius Hidden desktop tools).
enum ToolApiAuth {
    private static let emptyBodySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    static func signedGETHeaders(pathWithQuery: String, method: String = "GET") -> [String: String] {
        signedHeaders(pathWithQuery: pathWithQuery, method: method, body: Data())
    }

    static func signedPOSTHeaders(pathWithQuery: String, method: String = "POST", body: Data) -> [String: String] {
        signedHeaders(pathWithQuery: pathWithQuery, method: method, body: body)
    }

    private static func signedHeaders(pathWithQuery: String, method: String, body: Data) -> [String: String] {
        let ts = String(Int(Date().timeIntervalSince1970))
        let toolId = KratiusServeConfig.toolApiId
        let bodySha = body.isEmpty
            ? emptyBodySHA256
            : SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        let payload = "\(ts)|\(toolId)|\(method.uppercased())|\(pathWithQuery)|\(bodySha)"
        let key = SymmetricKey(data: Data(KratiusServeConfig.toolApiSecret.utf8))
        let sign = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: key)
        let signHex = sign.map { String(format: "%02x", $0) }.joined()
        return [
            "X-Tool-Id": toolId,
            "X-Tool-Ts": ts,
            "X-Tool-Sign": signHex,
            "User-Agent": BuildInfo.toolApiUserAgent,
        ]
    }
}