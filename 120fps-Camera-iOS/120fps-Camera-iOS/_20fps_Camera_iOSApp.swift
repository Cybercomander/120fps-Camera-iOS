//
//  _20fps_Camera_iOSApp.swift
//  120fps-Camera-iOS
//
//  Created by Carlos Ariel Ureta Armenta on 29/12/26.
//

import SwiftUI

@main
struct _20fps_Camera_iOSApp: App {
    @State private var model = CameraModel()

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                // Las pruebas usan la cámara directamente y fallan si la app deja la pantalla.
                Text("Prueba en curso.\nNo toques ni bloquees el iPhone.").font(.title).multilineTextAlignment(.center)
            } else { camera }
            #else
            camera
            #endif
        }
    }

    /// La pantalla no se apaga mientras se usa la cámara.
    private var camera: some View { CameraView(model: model).onAppear { UIApplication.shared.isIdleTimerDisabled = true } }
}
