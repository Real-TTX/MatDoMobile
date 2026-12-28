import MatKit
import SwiftUI

/// Under a field whose text is longer than the servers keep (`Limits`): by how much. Nothing when it fits. Saving waits until it does.
struct TooLongHint: View {
    let excess: Int

    var body: some View {
        if let hint = Limits.hint(excess) {
            Text(hint)
                .font(.footnote)
                .foregroundStyle(MatTheme.errorText)
                .accessibilityIdentifier("tooLong")
        }
    }
}
