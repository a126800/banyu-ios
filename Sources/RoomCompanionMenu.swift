import SwiftUI
struct RoomCompanionMenu: View {
    let roleName: String
    let showsContinue: Bool
    let onContinue: () -> Void
    let onTriad: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            List {
                if showsContinue { Button { onContinue(); dismiss() } label: { Label("继续和\(roleName)聊天", systemImage: "bubble.left.and.bubble.right") } }
                Button { onTriad(); dismiss() } label: { Label("三人修罗场", systemImage: "person.3.fill") }.accessibilityIdentifier("triad-open-scene")
                Text("左见、林创与 Load 在同一场公开对话中互动。").font(.footnote).foregroundColor(.secondary)
            }
            .navigationTitle("陪伴")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }.navigationViewStyle(.stack)
    }
}
