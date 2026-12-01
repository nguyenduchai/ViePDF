import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PageGridView: View {
    @Bindable var model: ViewerViewModel
    var body: some View {
        // Selection count and page actions float in the task bar at the bottom.
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 190), spacing: 18)], spacing: 18) {
                    ForEach(0..<model.pageCount, id: \.self) { index in
                        Button { model.selectPage(index, modifiers: NSApp.currentEvent?.modifierFlags ?? []) } label: {
                            PageThumbnailView(model: model, index: index, selected: model.selectedPageIndices.contains(index))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Trang %@" , String(describing: index + 1)))
                        .accessibilityAddTraits(model.selectedPageIndices.contains(index) ? .isSelected : [])
                        .onDrag {
                            if !model.selectedPageIndices.contains(index) { model.selectedPageIndices = [index] }
                            return NSItemProvider(object: "\(model.session.instanceID)|\(index)" as NSString)
                        }
                        .onDrop(of: [.text], isTargeted: nil) { drop($0, before: index) }
                        .contextMenu {
                            Button(L("Xem trang")) { model.goToPage(index); model.activateTask(.read) }
                            Button(L("Xoay phải")) { selectForContext(index); model.rotateSelectedPages() }
                            Button(L("Trích trang đã chọn…")) { selectForContext(index); model.extractSelectedPages() }
                            Button(L("Xóa trang đã chọn"), role: .destructive) { selectForContext(index); model.deleteSelectedPages() }
                        }
                    }
                    Color.clear.frame(height: 80).onDrop(of: [.text], isTargeted: nil) { drop($0, before: model.pageCount) }
                }.padding(20)
            }
        }.background(Color(nsColor: .underPageBackgroundColor))
            .help(L("⌘ bấm để chọn nhiều · ⇧ bấm để chọn khoảng · kéo trang để đổi thứ tự"))
    }

    private func selectForContext(_ index: Int) {
        if !model.selectedPageIndices.contains(index) { model.selectedPageIndices = [index] }
        model.goToPage(index)
    }

    private func drop(_ providers: [NSItemProvider], before target: Int) -> Bool {
        guard let provider = providers.first else { return false }
        let sessionID = model.session.instanceID.uuidString
        provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let value = value as? String else { return }
            let parts = value.split(separator: "|")
            guard parts.count == 2, parts[0] == sessionID, let index = Int(parts[1]) else { return }
            Task { @MainActor in
                let indices = model.selectedPageIndices.contains(index) ? model.selectedPageIndices : [index]
                model.movePages(indices, before: target)
            }
        }
        return true
    }
}
