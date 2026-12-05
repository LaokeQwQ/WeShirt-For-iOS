import CryptoKit
import Foundation
import Security

public enum PKCEGenerator {
    public static func randomBytes(count: Int) -> Data {
        precondition(count > 0, "Random byte count must be positive")
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed with status \(status)")
        return Data(bytes)
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func generateState(byteCount: Int = 32) -> String {
        base64URLEncode(randomBytes(count: byteCount))
    }

    /// Generates an RFC 7636 S256 code_verifier (43 chars for 32 random bytes).
    public static func generateCodeVerifier(byteCount: Int = 32) -> String {
        base64URLEncode(randomBytes(count: byteCount))
    }

    /// Computes RFC 7636 S256 code_challenge = BASE64URL(SHA256(ASCII(code_verifier))).
    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    /// Constant-time UTF-8 string comparison to prevent timing leaks on OAuth `state`.
    public static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var diff: UInt8 = left.count == right.count ? 0 : 1
        let maxLen = max(left.count, right.count)
        for index in 0..<maxLen {
            let a: UInt8 = index < left.count ? left[index] : 0
            let b: UInt8 = index < right.count ? right[index] : 0
            diff |= (a ^ b)
        }
        return diff == 0
    }
}
