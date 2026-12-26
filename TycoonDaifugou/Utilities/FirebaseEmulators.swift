#if DEBUG
import FirebaseAuth
import FirebaseDatabase
import FirebaseFirestore
import FirebaseFunctions
import Foundation

/// Points a Debug build at the local Firebase emulators so online play can be tested
/// without touching the live game. Launch with `-useFirebaseEmulators YES`.
enum FirebaseEmulators {
    private static let host = "127.0.0.1"

    static var isRequested: Bool {
        UserDefaults.standard.bool(forKey: "useFirebaseEmulators")
    }

    static func connectIfRequested() {
        guard isRequested else { return }

        // Ports match firebase.json.
        Auth.auth().useEmulator(withHost: host, port: 9099)
        Functions.functions().useEmulator(withHost: host, port: 5001)
        Database.database().useEmulator(withHost: host, port: 9000)

        let settings = FirestoreSettings()
        settings.host = "\(host):8080"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()
        Firestore.firestore().settings = settings

        // A session saved from the live project (or an earlier emulator) means nothing here.
        try? Auth.auth().signOut()
    }
}
#endif
