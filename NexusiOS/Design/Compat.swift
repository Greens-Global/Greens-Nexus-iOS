import SwiftUI

// Fallbacks for APIs newer than the app's minimum iOS (17). On iOS 26+ they
// use Liquid Glass and the new button roles; earlier versions get the closest
// older look.

extension View {
    /// Liquid Glass on iOS 26+, a frosted material underneath on earlier iOS.
    @ViewBuilder
    func nxGlass<S: Shape>(tint: Color? = nil, in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? .regular.interactive(), in: shape)
        } else if let tint {
            background(tint, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// `searchFocused` is iOS 18+; earlier, the field just isn't focused on open.
    @ViewBuilder
    func nxSearchFocused(_ focused: FocusState<Bool>.Binding) -> some View {
        if #available(iOS 18.0, *) {
            searchFocused(focused)
        } else {
            self
        }
    }
}

extension View {
    /// Swipe actions on rows outside a List need iOS 27; earlier, those rows
    /// just don't swipe.
    @ViewBuilder
    func nxSwipeActionsContainer() -> some View {
        if #available(iOS 27.0, *) {
            swipeActionsContainer()
        } else {
            self
        }
    }
}

extension Optional where Wrapped == ButtonRole {
    /// The confirm role (prominent button) on iOS 26+, a plain button before.
    static var nxConfirm: ButtonRole? {
        if #available(iOS 26.0, *) { .confirm } else { nil }
    }

    /// The close role (an ✕ button) on iOS 26+, a plain button before.
    static var nxClose: ButtonRole? {
        if #available(iOS 26.0, *) { .close } else { nil }
    }
}
