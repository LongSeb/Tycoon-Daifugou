import FirebaseAuth
import FirebaseCore
import FirebaseDatabase
import FirebaseFirestore
import FirebaseFunctions
import GoogleSignIn
import SwiftData
import SwiftUI
import TycoonDaifugouKit

@main
struct TycoonDaifugouApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var authService: AuthService
    @State private var syncManager: SyncManager
    @AppStorage("auth.guestModeEnabled") private var guestModeEnabled: Bool = false
    @AppStorage(TutorialState.storageKey) private var hasCompletedTutorial: Bool = false
    @AppStorage("notifications.enabled") private var notificationsEnabled: Bool = false

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            GameRecord.self,
            OpponentRecord.self,
            PlayerProfile.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    init() {
        FirebaseApp.configure()

        // Offline persistence for production builds.
        let firestoreSettings = FirestoreSettings()
        firestoreSettings.cacheSettings = PersistentCacheSettings(sizeBytes: NSNumber(value: 100 * 1024 * 1024))
        Firestore.firestore().settings = firestoreSettings

        _authService = State(wrappedValue: AuthService())
        _syncManager = State(wrappedValue: SyncManager())
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if !hasCompletedTutorial {
                    TutorialView()
                } else if authService.isAuthenticated || guestModeEnabled {
                    RootView()
                } else {
                    SignInView(onContinueAsGuest: { guestModeEnabled = true })
                }
            }
            .environment(authService)
            .environment(syncManager)
            .onOpenURL { url in
                GIDSignIn.sharedInstance.handle(url)
            }
            .onChange(of: authService.isAuthenticated) { _, isAuthed in
                if isAuthed {
                    Task { await syncManager.syncOnSignIn() }
                    if notificationsEnabled, let uid = authService.currentUser?.uid {
                        Task { await NotificationService.shared.uploadToken(uid: uid) }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .fcmTokenRefreshed)) { note in
                guard notificationsEnabled, let token = note.object as? String,
                      let uid = authService.currentUser?.uid else { return }
                Task { await NotificationService.shared.handleTokenRefresh(token: token, uid: uid, enabled: true) }
            }
        }
        .modelContainer(sharedModelContainer)
    }
}
