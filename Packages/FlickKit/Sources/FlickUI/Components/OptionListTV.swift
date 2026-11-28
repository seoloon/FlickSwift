#if os(tvOS)
import SwiftUI

/// tvOS: the choices of a `SelectRow` past `OptionList.inlineLimit`, in its
/// `FlickDialog`. Full-width rows, a check on the current one, which has the
/// focus as it opens; choosing saves and closes, Back closes without change.
struct OptionListTV<T: Hashable>: View {
    var title: String
    var options: [Choice<T>]
    @Binding var selection: T
    var close: () -> Void

    var body: some View {
        // As high as the rows while they fit; else a fixed height the remote scrolls (`DetailTV`'s overview).
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }.scrollClipDisabled().frame(height: 640.ui)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let checked = option.value == selection
                RowShell(label: option.label, action: {
                    selection = option.value
                    close()
                }) { _ in
                    Image(systemName: "checkmark")
                        .font(.flick(size: 15, weight: .semibold))
                        .opacity(checked ? 1 : 0)
                }
                .takesRemoteFocusOnAppear(checked)
                .accessibilityAddTraits(checked ? .isSelected : [])
            }
        }
    }
}
#endif
