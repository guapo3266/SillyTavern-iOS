import STCore
import SwiftUI

/// The top of the library: the covers of the latest chats taking turns,
/// starting with the last one.
struct CoverCarousel: View {
    struct Item: Identifiable, Equatable {
        let id: String
        /// Whose picture is on the cover: a group's first member.
        let character: TavernCharacter
        let name: String

        static func == (lhs: Item, rhs: Item) -> Bool {
            lhs.id == rhs.id && lhs.name == rhs.name && lhs.character.avatar == rhs.character.avatar
        }
    }

    let app: AppModel
    let items: [Item]
    let barHeight: CGFloat
    let onOpen: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var current: String?
    @State private var isVisible = false
    @State private var isGoingBack = false

    private var turn: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: isGoingBack ? .leading : .trailing),
            removal: .move(edge: isGoingBack ? .trailing : .leading)
        )
    }

    private var index: Int { items.firstIndex { $0.id == current } ?? 0 }

    var body: some View {
        let index = self.index
        VStack(spacing: 10) {
            ZStack {
                // One pushes the other out, like pages: fading through each
                // other mixed the letters of both names.
                let item = items[index]
                CoverView(app: app, character: item.character, name: item.name, style: .hero(barHeight: barHeight))
                    .id(item.id)
                    .transition(turn)
            }
            .overlay(alignment: .top) {
                // Ground for the clock, the search field and the buttons,
                // whatever color the cover is.
                LinearGradient(
                    stops: [
                        .init(color: ObsidianTheme.canvas.opacity(0.72), location: 0),
                        .init(color: ObsidianTheme.canvas.opacity(0.45), location: 0.6),
                        .init(color: ObsidianTheme.canvas.opacity(0), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: barHeight * 1.25)
                .allowsHitTesting(false)
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { onOpen(items[index].id) }
            // Alongside the list's own scrolling, never instead of it.
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        guard abs(value.translation.width) > max(50, abs(value.translation.height) * 1.5) else { return }
                        show(index + (value.translation.width < 0 ? 1 : -1), goingBack: value.translation.width > 0)
                    },
                including: items.count > 1 ? .all : .subviews
            )
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen(items[index].id) }

            if items.count > 1 {
                HStack(spacing: 6) {
                    ForEach(items.indices, id: \.self) { position in
                        Capsule()
                            .fill(position == index ? Color.primary : Color.primary.opacity(0.3))
                            .frame(width: position == index ? 20 : 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        // Starts over with every change, so a swipe gets its full turn too.
        .task(id: Turn(shown: items[index].id, count: items.count, runs: isVisible && scenePhase == .active && !reduceMotion)) {
            guard isVisible, scenePhase == .active, !reduceMotion, items.count > 1 else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            show(index + 1)
        }
        // The next one is ready before its turn.
        .task(id: items) {
            for item in items {
                guard !Task.isCancelled else { return }
                _ = await CoverCache.shared.load(CoverRequest(app: app, character: item.character))
            }
        }
        .onChange(of: items.first?.id) { _, first in
            // A new message puts its chat back in front.
            current = first
        }
    }

    private struct Turn: Hashable {
        let shown: String
        let count: Int
        let runs: Bool
    }

    private func show(_ position: Int, goingBack: Bool = false) {
        guard !items.isEmpty else { return }
        let next = items[(position + items.count) % items.count].id
        isGoingBack = goingBack
        // One pass later: the cover that leaves takes the direction it was
        // last drawn with.
        Task {
            withAnimation(.smooth(duration: 0.55)) { current = next }
        }
    }
}
