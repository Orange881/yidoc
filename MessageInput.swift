import SwiftUI
import AppKit

final class ComposerTextView: NSTextView {
    var send: () -> Void = {}
    override func keyDown(with event: NSEvent) {
        if [36,76].contains(Int(event.keyCode)) {
            if hasMarkedText() { super.keyDown(with:event); return }
            if event.modifierFlags.contains(.shift) { insertNewline(nil); return }
            if event.modifierFlags.intersection([.control,.option]).isEmpty { send(); return }
        }
        super.keyDown(with:event)
    }
}
struct MessageInput: NSViewRepresentable {
    @Binding var draft: String
    let submission: Int
    let send: () -> Void
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageInput
        init(_ parent:MessageInput){self.parent=parent}
        func textDidChange(_ notification:Notification) {
            if let text = notification.object as? NSTextView {parent.draft=text.string}
        }
    }
    func makeCoordinator()->Coordinator { Coordinator(self) }
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        let text=ComposerTextView()
        text.isRichText=false; text.drawsBackground=false; text.font = .systemFont(ofSize:15)
        text.textColor = .labelColor; text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding=0
        text.textContainer?.widthTracksTextView=true
        text.autoresizingMask = [.width]; text.isVerticallyResizable=true
        text.delegate=context.coordinator; text.send=send
        text.setAccessibilityLabel("输入翻译或转换要求")
        scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.autohidesScrollers=true; scroll.documentView=text
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context) {
        let didSend = context.coordinator.parent.submission != submission
        context.coordinator.parent=self
        guard let text=view.documentView as? ComposerTextView else{return}
        if didSend {
            text.unmarkText()
            text.string = draft
            text.undoManager?.removeAllActions(withTarget:text)
        } else if text.string != draft && !text.hasMarkedText(){text.string=draft}
        text.send=send
    }
}
