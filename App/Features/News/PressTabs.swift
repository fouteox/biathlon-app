import SwiftUI

/// The two views of an athlete's, a team's or an event's screen: what the screen is for, which it
/// opens on, and its press.
enum ScreenPane: Hashable {
    case main
    case news
}

extension View {
    /// Tabs between the screen's own content and its press, pinned under the title in a bar of their
    /// own that the lists scroll under (HIG Segmented controls: closely related subviews). Apart, the
    /// press no longer pushes the results below the fold, and its tab stays in sight however long
    /// the season makes them.
    ///
    /// The screen keeps an inline title: a large one under the bar's scroll edge effect showed
    /// blurred and flickered (FB21613303). On iOS 27.1 the navigation bar minimizes as the list
    /// scrolls, taking the title with it and shrinking the safe area the tabs sit in, as on the
    /// standings (#63): it stays. iOS 27.2 no longer minimizes it here.
    func pressTabs(_ pane: Binding<ScreenPane>, main: LocalizedStringResource) -> some View {
        safeAreaBar(edge: .top) {
            Picker("Sections", selection: pane) {
                Text(main).tag(ScreenPane.main)
                Text("News").tag(ScreenPane.news)
            }
            .pickerStyle(.tabs)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
    }
}
