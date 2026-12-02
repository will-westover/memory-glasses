import ARKit
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        view.automaticallyUpdatesLighting = false

        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}
