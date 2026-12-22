import SwiftUI

/// Under a junk location: why a clean leaves it, or part of it, for now.
struct InUseNote: View {
    let inUse: OverviewModel.InUse
    /// The size of the whole location.
    let size: Int64

    var body: some View {
        text
            .font(.caption)
            .foregroundStyle(Theme.info)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var text: Text {
        guard inUse.bytes >= size else {
            let bytes = CleanupViewModel.formatBytes(inUse.bytes)
            return inUse.isBuilding ? Text("\(bytes) left alone: a build is running") : Text("\(bytes) left alone: apps are open")
        }
        if inUse.isBuilding { return Text("A build is running: left alone") }
        return inUse.apps.count == 1 ? Text("\(inUse.apps[0]) is open: left alone") : Text("Its apps are open: left alone")
    }
}
