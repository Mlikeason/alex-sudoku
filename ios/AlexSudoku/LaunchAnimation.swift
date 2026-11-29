import SwiftUI

struct LaunchAnimation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit: Set<Int> = []
    let onFinish: () -> Void

    // Traverse the grid out of order, with slightly uneven pauses.
    private let sequence = [4, 0, 7, 2, 3, 8, 1, 6, 5]
    private let delays = [0, 68, 65, 104, 54, 91, 61, 79, 58]

    var body: some View {
        ZStack {
            Color(red: 12 / 255, green: 5 / 255, blue: 3 / 255)
                .ignoresSafeArea()
            RadialGradient(colors: [Color.orange.opacity(lit.isEmpty ? 0.07 : 0.22), .clear],
                           center: .center, startRadius: 8, endRadius: 122)
                .frame(width: 250, height: 250)
            VStack(spacing: 7) {
                ForEach(0..<3) { row in
                    HStack(spacing: 7) {
                        ForEach(0..<3) { column in
                            dot(row * 3 + column)
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
        .task {
            do {
                if reduceMotion {
                    lit = Set(sequence)
                    try await Task.sleep(for: .milliseconds(700))
                } else {
                    for (index, delay) in zip(sequence, delays) {
                        try await Task.sleep(for: .milliseconds(delay))
                        withAnimation(.easeOut(duration: 0.15)) { _ = lit.insert(index) }
                    }
                    try await Task.sleep(for: .milliseconds(730))
                }
                try Task.checkCancellation()
                onFinish()
            } catch {
                // The animation view may disappear if its scene closes.
            }
        }
    }

    private func dot(_ index: Int) -> some View {
        let isLit = lit.contains(index)
        let gold = index == 4 ? Color(red: 1, green: 0.88, blue: 0.57) : Color(red: 1, green: 0.69, blue: 0.25)
        return Circle()
            .fill(Color(red: 0.20, green: 0.11, blue: 0.045))
            .overlay {
                Circle()
                    .fill(.radialGradient(colors: [gold, gold.opacity(0.75)], center: .topLeading,
                                          startRadius: 0, endRadius: 40))
                    .shadow(color: gold.opacity(0.57), radius: index == 4 ? 13 : 7)
                    .opacity(isLit ? 1 : 0)
            }
            .frame(width: 37, height: 37)
    }
}
