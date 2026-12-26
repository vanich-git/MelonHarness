import Foundation
import CryptoKit
import CommonCrypto

/// Optional password encryption for settings backups: AES-256-GCM with a
/// PBKDF2-HMAC-SHA256 derived key. Plain ZIP archives stay readable.
enum BackupCrypto {
    static let magic = Data("MELONBK2".utf8)
    private static let saltBytes = 16
    private static let ivBytes = 12
    private static let tagBytes = 16
    private static let rounds: UInt32 = 120_000

    enum CryptoError: LocalizedError {
        case notEncrypted
        case damaged
        case password
        case keyDerivation

        var errorDescription: String? {
            switch self {
            case .notEncrypted: return "Архив не зашифрован."
            case .damaged: return "Зашифрованный архив повреждён."
            case .password: return "Неверный пароль или повреждённый архив."
            case .keyDerivation: return "Не удалось вывести ключ шифрования."
            }
        }
    }

    static func isEncrypted(_ data: Data) -> Bool {
        data.count > magic.count && data.prefix(magic.count) == magic
    }

    private static func randomData(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    private static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        var key = Data(count: 32)
        let pw = Array(password.utf8)
        let status = key.withUnsafeMutableBytes { keyPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pw,
                    pw.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    rounds,
                    keyPtr.bindMemory(to: UInt8.self).baseAddress,
                    32
                )
            }
        }
        guard status == kCCSuccess else { throw CryptoError.keyDerivation }
        return SymmetricKey(data: key)
    }

    static func encrypt(zip: Data, password: String) throws -> Data {
        guard let pwData = password.data(using: .utf8), !pwData.isEmpty else {
            throw CryptoError.keyDerivation
        }
        let salt = randomData(saltBytes)
        let iv = randomData(ivBytes)
        let key = try deriveKey(password: password, salt: salt)
        let sealed = try AES.GCM.seal(zip, using: key, nonce: try AES.GCM.Nonce(data: iv))
        return magic + salt + iv + sealed.tag + sealed.ciphertext
    }

    static func decrypt(_ data: Data, password: String) throws -> Data {
        guard isEncrypted(data), password.data(using: .utf8)?.isEmpty == false else {
            throw CryptoError.password
        }
        let header = magic.count + saltBytes + ivBytes + tagBytes
        guard data.count > header else { throw CryptoError.damaged }
        let start = data.startIndex
        let salt = data.subdata(in: (start + magic.count)..<(start + magic.count + saltBytes))
        let iv = data.subdata(in: (start + magic.count + saltBytes)..<(start + magic.count + saltBytes + ivBytes))
        let tag = data.subdata(in: (start + magic.count + saltBytes + ivBytes)..<(start + header))
        let body = data.subdata(in: (start + header)..<data.endIndex)
        do {
            let key = try deriveKey(password: password, salt: salt)
            let box = try AES.GCM.SealedBox(nonce: try AES.GCM.Nonce(data: iv), ciphertext: body, tag: tag)
            return try AES.GCM.open(box, using: key)
        } catch let error as CryptoError {
            throw error
        } catch {
            throw CryptoError.password
        }
    }
}
