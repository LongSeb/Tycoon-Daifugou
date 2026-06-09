import FirebaseFirestore
import FirebaseMessaging
import UserNotifications

@MainActor final class NotificationService {
    static let shared = NotificationService()
    private init() {}

    private let db = Firestore.firestore()

    // MARK: - Permission

    func requestPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
            if granted {
                await MainActor.run {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
            return granted
        } catch {
            return false
        }
    }

    func currentAuthorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    // MARK: - Token management

    func uploadToken(uid: String) async {
        guard let token = Messaging.messaging().fcmToken else { return }
        try? await db.collection("players").document(uid).updateData(["fcmToken": token])
    }

    func clearToken(uid: String) async {
        try? await db.collection("players").document(uid).updateData([
            "fcmToken": FieldValue.delete(),
        ])
    }

    func handleTokenRefresh(token: String, uid: String, enabled: Bool) async {
        guard enabled else { return }
        try? await db.collection("players").document(uid).updateData(["fcmToken": token])
    }
}
