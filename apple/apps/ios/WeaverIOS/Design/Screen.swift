#if os(iOS)
import SwiftUI
import InspectorKit

struct ScreenSearch {
    @Binding var text: String
    let prompt: String
    var scope: Binding<FlowSearchScope>?
    /// Changes when something outside the bar asks for the search field.
    var activation = 0
}

/// Weaver's own top bar in place of the navigation bar: title, round actions,
/// and a search field that takes the title's place while in use.
private struct ScreenChrome<Trailing: View, Accessory: View>: ViewModifier {
    let title: String
    let subtitle: String?
    let isRoot: Bool
    let search: ScreenSearch?
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.dismiss) private var dismiss
    @State private var isSearching = false
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) { bar }
            .background { Color.canvas.ignoresSafeArea() }
            .toolbar(.hidden, for: .navigationBar)
            .background { BackSwipe().frame(width: 0, height: 0) }
            .onAppear { isSearching = isSearching || !(search?.text.isEmpty ?? true) }
            .onChange(of: search?.activation) { _, _ in
                withAnimation(.snappy(duration: 0.22)) { isSearching = true }
                isFocused = true
            }
            .onChange(of: search?.text) { _, text in
                if let text, !text.isEmpty { isSearching = true }
            }
    }

    private var bar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if !isRoot {
                    RoundButton("Back", systemImage: "chevron.left") { dismiss() }
                }
                if let search, isSearching {
                    SearchField(prompt: search.prompt, text: search.$text, focus: $isFocused)
                    Button("Cancel") {
                        search.text = ""
                        isFocused = false
                        withAnimation(.snappy(duration: 0.22)) { isSearching = false }
                    }
                    .font(.subheadline).foregroundStyle(.inkMuted)
                    .buttonStyle(.press)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(isRoot ? .title2.weight(.semibold) : .headline)
                            .foregroundStyle(.ink)
                            .lineLimit(1).truncationMode(.middle)
                            .accessibilityAddTraits(.isHeader)
                        if let subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.inkMuted)
                                .lineLimit(1).contentTransition(.numericText())
                        }
                    }
                    .padding(.leading, isRoot ? 4 : 2)
                    Spacer(minLength: 4)
                    // A root screen's search lives in the dock.
                    if search != nil, !isRoot {
                        RoundButton("Search", systemImage: "magnifyingglass") {
                            withAnimation(.snappy(duration: 0.22)) { isSearching = true }
                            isFocused = true
                        }
                    }
                    trailing()
                }
            }
            .frame(minHeight: 46)
            .padding(.horizontal, 14)
            if let scope = search?.scope, isSearching {
                SegmentedBar(options: FlowSearchScope.allCases, selection: scope) { $0.rawValue }
                    .padding(.horizontal, 16)
                    .transition(.opacity)
            }
            accessory()
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background {
            Color.canvas.ignoresSafeArea()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.canvas, .canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16).offset(y: 16)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    func screen<Trailing: View, Accessory: View>(
        _ title: String, subtitle: String? = nil, isRoot: Bool = false, search: ScreenSearch? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) -> some View {
        modifier(ScreenChrome(title: title, subtitle: subtitle, isRoot: isRoot, search: search,
                              trailing: trailing, accessory: accessory))
    }
}

/// Keeps the edge swipe working: UIKit turns it off with the navigation bar.
private struct BackSwipe: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let stack = navigationController else { return false }
            return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
        }
    }
}

/// A sheet's frame: round close and confirm buttons on either side of its
/// title, on Weaver's own surface.
struct SheetFrame<Content: View>: View {
    struct Action {
        let title: LocalizedStringKey
        var systemImage = "checkmark"
        var isEnabled = true
        let perform: () -> Void
    }

    let title: String
    var confirm: Action?
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 60)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    RoundButton("Close", systemImage: "xmark", action: close)
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    if let confirm {
                        Button(action: confirm.perform) {
                            Image(systemName: confirm.systemImage)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(confirm.isEnabled ? Color.canvas : .inkFaint)
                                .frame(width: 40, height: 40)
                                .background(confirm.isEnabled ? Color.ink : .raised, in: .circle)
                                .padding(2)
                        }
                        .buttonStyle(.press)
                        .disabled(!confirm.isEnabled)
                        .accessibilityLabel(confirm.title)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 8)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .foregroundStyle(.ink)
        .tint(.ink)
        .presentationBackground(.floating)
        .presentationDragIndicator(.hidden)
    }
}
#endif
