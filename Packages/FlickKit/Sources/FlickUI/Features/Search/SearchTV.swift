#if os(tvOS)
import SwiftUI

/// tvOS Search: the system's inline keyboard (a grid, at the top) over the
/// results. The stack has no destination: cards and tiles go through the
/// `Router`, exactly as on the other platforms.
struct SearchTV<Content: View>: View {
    @Binding var term: String
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack { content }
            .searchable(text: $term, prompt: L("Titles, people, collections"))
    }
}
#endif
