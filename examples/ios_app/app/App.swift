import Greeting
import SwiftUI

@main
struct HelloJuice: App {
    var body: some Scene {
        WindowGroup {
            Text(JuiceGreeting())
        }
    }
}
