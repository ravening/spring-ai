//
//  ContentView.swift
//  Bank Agent
//

import SwiftUI

struct ContentView: View {
    @StateObject private var app = AppContext()

    var body: some View {
        RootView()
            .environmentObject(app)
    }
}

#Preview {
    ContentView()
}
