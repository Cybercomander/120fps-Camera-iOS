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
            if CommandLine.arguments.contains("-probe") { ProbeView() } else { ContentView() }
            #else
            ContentView()
            #endif
        }
    }
}
