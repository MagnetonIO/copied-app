import SwiftUI

public extension View {
    @ViewBuilder
    func copiedToolbarControl() -> some View {
        #if os(macOS)
        self.buttonStyle(.borderless).controlSize(.small)
        #else
        self
        #endif
    }
}
