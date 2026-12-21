import SwiftUI

@main
struct TimingTrainerApp: App {
    var body: some Scene {
        WindowGroup {
            ZStack {
                Color(red: 0.008, green: 0.024, blue: 0.090).ignoresSafeArea()
                Text("Timing Trainer")
                    .font(.system(size: 34, weight: .black))
                    .foregroundStyle(.white)
            }
            .preferredColorScheme(.dark)
        }
    }
}
