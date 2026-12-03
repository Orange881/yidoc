import SwiftUI
import Quartz

struct FileSelection: Identifiable {
    let url: URL
    var id: URL { url }
}
private struct QuickLookDocument: NSViewRepresentable {
    let url: URL
    func makeNSView(context:Context) -> QLPreviewView {
        let view = QLPreviewView(frame:.zero,style:.normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
}
struct FilePreview: View {
    let url: URL
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:"doc.text")
                Text(url.lastPathComponent).font(.headline).lineLimit(1)
                Spacer()
                if FileManager.default.fileExists(atPath:url.path) {
                    Button("打开文件"){ NSWorkspace.shared.open(url) }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label:{ Image(systemName:"folder") }.help("在访达中显示")
                }
                Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }.padding(12)
            Divider()
            if FileManager.default.fileExists(atPath:url.path) {
                QuickLookDocument(url:url)
            } else {
                Text("文件已移动或删除，请重新附上文件。").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(minWidth:560,idealWidth:750,minHeight:420,idealHeight:580)
    }
}
