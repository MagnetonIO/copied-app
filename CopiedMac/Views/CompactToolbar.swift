import SwiftUI

extension ToolbarContent {
    // Keep this availability branch in the app module: exporting it from
    // CopiedKit hits Swift's opaque-toolbar descriptor bug in Release builds.
    @ToolbarContentBuilder
    func copiedCompactBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
