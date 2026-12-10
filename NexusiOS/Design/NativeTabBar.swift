import SwiftUI
import UIKit

/// The system `UITabBar` on its own, so it can be given any width. That keeps
/// its real Liquid Glass and its press-and-slide lens, while leaving room
/// beside it for a separate button (as the Flipkart app does with its AI
/// button). SwiftUI's `TabView` always spans the full width, and a sixth tab
/// there pushes one of the five out.
struct NativeTabBar: UIViewRepresentable {
    let modules: [AppModule]
    @Binding var selection: AppModule

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.delegate = context.coordinator
        bar.tintColor = UIColor(Color.nx.brand)
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return bar
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        context.coordinator.selection = $selection
        // Rebuild the items only when the set of tabs changes; replacing them
        // on every update would cut the lens animation short.
        if context.coordinator.modules != modules {
            context.coordinator.modules = modules
            bar.items = modules.enumerated().map { index, module in
                UITabBarItem(title: module.title,
                             image: UIImage(named: module.icon),
                             selectedImage: UIImage(named: module.iconSelected))
                    .tagged(index)
            }
        }
        if let index = modules.firstIndex(of: selection), let item = bar.items?[index] {
            if bar.selectedItem !== item { bar.selectedItem = item }
        } else if bar.selectedItem != nil {
            // A module that isn't on the bar (opened from Action): no tab lit.
            bar.selectedItem = nil
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITabBar, context: Context) -> CGSize? {
        let width = proposal.width ?? UIView.layoutFittingExpandedSize.width
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        var selection: Binding<AppModule>
        var modules: [AppModule] = []

        init(selection: Binding<AppModule>) { self.selection = selection }

        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            guard modules.indices.contains(item.tag) else { return }
            selection.wrappedValue = modules[item.tag]
        }
    }
}

private extension UITabBarItem {
    func tagged(_ tag: Int) -> UITabBarItem {
        self.tag = tag
        return self
    }
}

/// Tells the tab screens how much room the bar takes at the bottom, so lists
/// scroll clear of it and bottom-pinned bars sit above it.
///
/// SwiftUI insets don't reach through the tabs' NavigationStacks, so this
/// sets `additionalSafeAreaInsets` on the UIKit tab controller behind the
/// TabView instead; UIKit passes that down to every pushed screen.
struct TabBarClearance: UIViewRepresentable {
    let height: CGFloat

    func makeUIView(context: Context) -> ClearanceView { ClearanceView() }

    func updateUIView(_ view: ClearanceView, context: Context) {
        view.height = height
    }

    final class ClearanceView: UIView {
        var height: CGFloat = 0 { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let root = window?.rootViewController,
                  let tabs = Self.tabController(in: root) else { return }
            // The bar reaches the screen edge; the home-indicator part of it is
            // already in the safe area.
            let extra = max(0, height - (window?.safeAreaInsets.bottom ?? 0))
            if tabs.additionalSafeAreaInsets.bottom != extra {
                tabs.additionalSafeAreaInsets.bottom = extra
            }
        }

        private static func tabController(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let found = tabController(in: child) { return found }
            }
            return nil
        }
    }
}
