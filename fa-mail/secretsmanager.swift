//
//  secretsmanager.swift
//  fa-mail
//
//  Created by Sebastian Campos on 3/7/25.
//
import KeychainAccess

struct Credentials {
    var username: String
    var password: String
}

struct MailSessionRecord {
    var token: String
    var username: String
    var expiresAt: Date
}


class MyKeychainManager {

    // let keychain = Keychain(service: "com.friendlyautomations.fa-mail")
    private static let sessionService = "com.friendlyautomations.fa-mail"
    private static let sessionAccount = "mailSession"
    
    

    // Store username and password securely in Keychain
    static func storeCredentials(username: String, password: String) -> Bool {
        let credentials = Credentials(username: username, password: password)
        let account = credentials.username
        let password = credentials.password.data(using: String.Encoding.utf8)!
        let query: [String: Any] = [kSecClass as String: kSecClassInternetPassword,
                                    kSecAttrAccount as String: account,
                                    kSecAttrServer as String: "mail.friendlyautomations.com",
                                    kSecValueData as String: password]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {return false}
        return true
    }

    // Retrieve username and password from Keychain
    static func retrieveCredentials() -> (username: String?, password: String?) {
        let query: [String: Any] = [kSecClass as String: kSecClassInternetPassword,
                                    kSecAttrServer as String: "mail.friendlyautomations.com",
                                    kSecMatchLimit as String: kSecMatchLimitOne,
                                    kSecReturnAttributes as String: true,
                                    kSecReturnData as String: true]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard let existingItem = item as? [String : Any],
            let passwordData = existingItem[kSecValueData as String] as? Data,
            let password = String(data: passwordData, encoding: String.Encoding.utf8),
            let account = existingItem[kSecAttrAccount as String] as? String
        else {
            return (nil, nil)
        }
        let credentials = Credentials(username: account, password: password)
        return (credentials.username, credentials.password)
    }
    
    
    static func storeSession(_ session: MailSessionRecord) {
        let payload: [String: Any] = [
            "token": session.token,
            "username": session.username,
            "expiresAt": session.expiresAt.timeIntervalSince1970
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sessionService,
            kSecAttrAccount as String: sessionAccount
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        if SecItemUpdate(base as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            SecItemAdd(add as CFDictionary, nil)
        }
        
    }
    
    static func retrieveSession() -> MailSessionRecord? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sessionService,
            kSecAttrAccount as String: sessionAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["token"] as? String,
              let username = json["username"] as? String,
              let expires = json["expiresAt"] as? TimeInterval else { return nil }
        return MailSessionRecord(
            token: token,
            username: username,
            expiresAt: Date(timeIntervalSince1970: expires)
        )
        
    }
    
    static func clearSession() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sessionService,
            kSecAttrAccount as String: sessionAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
    

}

