import SwiftUI

// The command-line SDK ships the State wrapper without the Xcode macro plug-in.
typealias Local<Value> = SwiftUI.State<Value>
