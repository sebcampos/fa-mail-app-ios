//
//  apnmanager.swift
//  fa-mail
//
//  Created by Sebastian Campos on 3/11/25.
//

import UIKit
import UserNotifications

class APNManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = APNManager()
    private let apiBase = "https://app.friendlyautomations.com/api/apn"
    private var pendingUsername: String?
    private var pendingPassword: String?
    private var badgeCount: Int {
        get { UserDefaults.standard.integer(forKey: "badgeCount") }
        set { UserDefaults.standard.set(newValue, forKey: "badgeCount")}
    }
    
    
    // Method to register for push notifications
    func registerForPushNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if granted {
                DispatchQueue.main.async {
                    // Register the device for remote notifications
                    UIApplication.shared.registerForRemoteNotifications()
                }
            } else {
                print("Push Notification permission denied: \(String(describing: error))")
            }
        }
    }
    
    
    
    // This method gets called when the APNs successfully assigns a device token
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let deviceToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        let previous = UserDefaults.standard.string(forKey: "deviceToken")
        UserDefaults.standard.set(deviceToken, forKey: "deviceToken")
        if let user = pendingUsername, let pass = pendingPassword, !hasFreshSession(for: user) {
            createSession(username: user, password: pass, completion: nil)
        } else if  previous != deviceToken {
            sendDeviceTokenToServer()
        }
    }
    
    func startSession(username: String, password: String) {
        pendingUsername = username
        pendingPassword = password
        if UserDefaults.standard.string(forKey: "deviceToken") == nil {
            return
        }
        if hasFreshSession(for: username) {
            sendDeviceTokenToServer()
            refreshSessionIfNeeded()
        } else {
            createSession(username: username, password: password, completion: nil)
        }
    }
    
    func createSession(username: String, password: String, completion: ((Int?) -> Void)?) {
        guard let token = UserDefaults.standard.string(forKey: "deviceToken"),
                !token.isEmpty,
                let url = URL(string: "\(apiBase)/mail/session/")
                else {
                    completion?(nil)
                    return
                }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "username": username, "password": password, "token": token
        ])
        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode
            if let error = error {
                print("createSession failed: \(error.localizedDescription)")
            } else if code == 202, let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let session = json["session"] as? String {
                let expiresIn = json["expires_in"] as? Int ?? 604800
                MyKeychainManager.storeSession(MailSessionRecord(
                    token: session, username: username, expiresAt: Date().addingTimeInterval(
                        TimeInterval(expiresIn)
                    )
                ))
            } else {
                print("createSession HTTP \(code ?? 0)")
            }
            completion?(code)
        }.resume()
    }
    
    func sendDeviceTokenToServer() {
        guard let email = UserDefaults.standard.string(forKey: "userEmail"),
              let token = UserDefaults.standard.string(forKey: "deviceToken"),
              let url = URL(string: "\(apiBase)/device-token/") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["email": email, "token": token])
        sendAuthenticated(request)
    }
    
    // Handle errors in registration
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("Failed to register for push notifications: \(error.localizedDescription)")
    }
    
    func resetAlertCount() {
        setAlertCount(0)
    }
    
    /// Set the badge on the phone and the server's alert count to an exact number.
    /// The server adds 1 to this count each time it pushes a new email.
    func setAlertCount(_ count: Int) {
        let count = max(count, 0)
        UNUserNotificationCenter.current().setBadgeCount(count) { error in
            if let error = error { print("Error setting badge: \(error.localizedDescription)") }
        }
        
        guard let session = MyKeychainManager.retrieveSession(), session.expiresAt > Date(),
              let url = URL(string: "\(apiBase)/device-token/count/") else { return }
                
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["count": count])
        
        URLSession.shared.dataTask(with: request) { _, response, error in
            if let error = error {
                print("setAlertCount failed: \(error.localizedDescription)")
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 {
                MyKeychainManager.clearSession()
                // optionally notify the UI to show login
            } else if !(200..<300).contains(code) {
                print("setAlertCount HTTP \(code)")
            }
        }.resume()
    }
    
    /// Take one off the badge, e.g. when an unread email is opened.
    func decrementAlertCount() {
        setAlertCount(badgeCount - 1)
    }
    
    
    private func sendAuthenticated(_ request: URLRequest) {
        refreshSessionIfNeeded()
        var request = request
        let session = MyKeychainManager.retrieveSession()
        if let session = session {
            request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        }
        URLSession.shared.dataTask(with: request) { _, response, error in
            if let error = error {
                print("API request failed: \(error.localizedDescription)")
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401, session != nil {
                DispatchQueue.main.async { self.returnToLogin() }
            } else if !(200...299).contains(code) {
                print("API request HTTP \(code)")
            }
        }.resume()
        
    }
    
    private func hasFreshSession(for username: String) -> Bool {
        guard let session = MyKeychainManager.retrieveSession(),
              session.username == username,
              session.expiresAt > Date() else { return false }
        return true
    }
    
    private func refreshSessionIfNeeded() {
        guard let session = MyKeychainManager.retrieveSession(),
              session.expiresAt.timeIntervalSinceNow < 24 * 3600,
              let user = pendingUsername, let pass = pendingPassword,
              user == session.username else { return }
        createSession(username: user, password: pass, completion: nil)
    }
    
    func returnToLogin() {
        MyKeychainManager.clearSession()
        pendingUsername = nil
        pendingPassword = nil
        UserDefaults.standard.removeObject(forKey: "userEmail")
        let nav = UINavigationController(rootViewController: LoginViewController())
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow } ) else { return }
        window.rootViewController = nav
        UIView.transition(with: window, duration: 0.3, options: .transitionCrossDissolve, animations: nil)
    }
    
}
