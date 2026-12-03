import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
    override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if contexts.contains(where: { $0.url.scheme == "gugaschedule" && $0.url.host == "timetable" }) {
            (UIApplication.shared.delegate as? AppDelegate)?.navigation?.invokeMethod("timetable", arguments: nil)
        } else {
            super.scene(scene, openURLContexts: contexts)
        }
    }
}
