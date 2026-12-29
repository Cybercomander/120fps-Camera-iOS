//
//  _20fps_Camera_iOSApp.swift
//  120fps-Camera-iOS
//
//  Created by Carlos Ariel Ureta Armenta on 29/12/26.
//

import SwiftUI

@main
struct _20fps_Camera_iOSApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                Color.black // Las pruebas en el iPhone usan la cámara directamente.
            } else if CommandLine.arguments.contains("-probe") { ProbeView() } else { CameraView() }
            #else
            CameraView()
            #endif
        }
    }
}
