import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct SessionModel: Decodable {
    let endpoint, model, key: String
    static let current: SessionModel? = {
        guard CommandLine.arguments.contains("--session-model"),
              let config = try? JSONDecoder().decode(SessionModel.self, from: FileHandle.standardInput.readDataToEndOfFile()) else { return nil }
        UserDefaults.standard.set(config.endpoint, forKey:"endpoint")
        UserDefaults.standard.set(config.model, forKey:"model")
        return config
    }()
}

struct Turn: Identifiable {
    let id = UUID()
    let user: Bool
    let text: String
    var document: URL?
}

struct PendingMessage: Identifiable {
    let id = UUID()
    let text: String
    let attachment: URL?
}

struct Answer: Decodable {
    let message: String?
    let error: String?
    let document: String?
}

struct TraceStep: Decodable, Identifiable {
    let id, title, kind, detail: String
    var state: String
    let httpStatus: Int?
    let request, response: String?
    let seconds: Double
}
struct EventLine: Decodable { let event: TraceStep }
struct RunLog: Identifiable {
    let id = UUID()
    let started = Date()
    var steps: [TraceStep] = []

    var interrupted = false

    var activity: String? {
        if steps.isEmpty { return "正在启动任务…" }
        guard let step = steps.last(where: { $0.state == "running" }) else { return nil }
        return step.title + "…"
    }

    mutating func record(_ event: TraceStep) {
        if let index = steps.firstIndex(where: { $0.id == event.id }) {
            steps[index] = event
        } else {
            steps.append(event)
        }
    }
}

// A turn can be superseded before its background queue even starts.
final class WorkerHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func start(_ worker: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { throw CancellationError() }
        try worker.run()
        process = worker
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        // The worker establishes its group before starting Pi or LibreOffice.
        if getpgid(pid) == pid { kill(-pid, SIGTERM) }
        else { process.terminate() }
    }
}

func runWorker(_ request: Data, handle: WorkerHandle, onEvent: @escaping @Sendable (TraceStep) -> Void, onReply: @escaping @Sendable (Answer) -> Void) throws {
    let worker = Bundle.main.resourceURL!.appendingPathComponent("desktop_worker.py")
    let runner = Process()
    let resources = worker.deletingLastPathComponent()
    let packagedPython = resources.appendingPathComponent("runtime/python/bin/python3")
    if FileManager.default.fileExists(atPath:resources.appendingPathComponent("runtime").path) {
        runner.executableURL = packagedPython
    } else {
        runner.executableURL = URL(fileURLWithPath:ProcessInfo.processInfo.environment["YIGAO_PYTHON"] ?? "/usr/bin/python3")
    }
    runner.arguments = ["-B", worker.path]
    let input = Pipe(), output = Pipe()
    runner.standardInput = input
    runner.standardOutput = output
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try handle.start(runner)
    try input.fileHandleForWriting.write(contentsOf: request)
    try input.fileHandleForWriting.close()
    var pending = Data()
    while true {
        let chunk = output.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        pending.append(chunk)
        while let end = pending.firstIndex(of: 10) {
            let line = Data(pending[..<end])
            pending.removeSubrange(...end)
            if let envelope = try? JSONDecoder().decode(EventLine.self, from: line) {
                onEvent(envelope.event)
            } else {
                let reply = try JSONDecoder().decode(Answer.self, from: line)
                guard [reply.message, reply.error].contains(where: {
                    guard let text = $0 else { return false }
                    return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }) else { throw CocoaError(.fileReadCorruptFile) }
                onReply(reply)
                return
            }
        }
    }
    throw CocoaError(.fileReadCorruptFile)
}

struct Chat: View {
    @Binding var title: String
    @Binding var showSidebar: Bool
    @State private var debug = false
    @State private var logs: [RunLog] = []
    @State private var selectedRun: UUID?
    @FocusState private var composing: Bool
    @EnvironmentObject var profiles: Profiles
    @EnvironmentObject var library: TermLibrary
    @State private var glossaryOpen=false
    @State private var detailID: String?
    @State var draft = ""
    @State private var submission = 0
    @State private var queue: [PendingMessage] = []
    @State private var preview: FileSelection?
    @State var settings = false
    @State private var activeRun: UUID?
    @State private var worker: WorkerHandle?
    private var busy: Bool { activeRun != nil }
    @State var dragging = false
    @State var attachment: URL?
    @State var currentFile: URL?
    @State private var currentFileTurn: UUID?
    @State var turns: [Turn] = []
    @State var context: [[String:String]] = []
    let green = Color(red: 0.12, green: 0.34, blue: 0.29)

    func append(_ text: String) { turns.append(Turn(user: false, text: text)) }
    func attach(_ url: URL) {
        guard ["docx", "pdf"].contains(url.pathExtension.lowercased()) else { append("请附上 Word（.docx）或 PDF 文件。"); return }
        attachment = url
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "docx")!, .pdf]
        if panel.runModal() == .OK, let url = panel.url { attach(url) }
    }
    func send() { submit(enqueue:false) }

    func submit(enqueue: Bool) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || attachment != nil else { return }
        let pending = PendingMessage(text:text, attachment:attachment)
        draft = ""
        attachment = nil
        submission += 1
        if busy && enqueue { queue.append(pending); return }
        if busy { interrupt() }
        process(pending)
    }

    func interrupt() {
        guard let id = activeRun else { return }
        activeRun = nil
        worker?.cancel()
        worker = nil
        if let i = logs.firstIndex(where: { $0.id == id }) {
            logs[i].interrupted = true
            for j in logs[i].steps.indices where logs[i].steps[j].state == "running" {
                logs[i].steps[j].state = "cancelled"
            }
        }
        let notice = "上一项任务已中断。"
        append(notice)
        context.append(["role":"assistant","text":notice])
    }

    func process(_ pending: PendingMessage) {
        let text = pending.text
        let addedFile = pending.attachment
        let file = addedFile ?? currentFile
        if let addedFile, let currentFile, addedFile != currentFile { context = [] }
        let label = addedFile.map { "附件：" + $0.lastPathComponent } ?? ""
        let line = [label,text].filter { !$0.isEmpty }.joined(separator:"\n")
        if turns.isEmpty { title = file?.deletingPathExtension().lastPathComponent ?? String(text.prefix(18)) }
        let turn = Turn(user:true,text:text,document:addedFile)
        turns.append(turn)
        if addedFile != nil { currentFileTurn = turn.id }
        currentFile = file
        context.append(["role":"user","text":line,"turn":turn.id.uuidString])
        if text.isEmpty && context.count == 1 {
            let question = "收到文档。你想翻成哪种语言，还是只转换格式？"
            append(question); context.append(["role":"assistant","text":question]); finish(); return
        }
        let output = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YiGao/Translations/" + UUID().uuidString)
        var request: [String:Any] = ["config":profiles.current.requestConfig,
                                     "source":file?.path ?? "", "output":output.path,
                                     "terms":library.entries.map { ["source":$0.source,"translation":$0.translation,"language":$0.language] },
                                     "messages":context.suffix(24).map { $0.filter { $0.key != "turn" } }]
        if let reviewer = profiles.items.first(where: { $0.id == profiles.current.visualReviewer }) {
            request["visualConfig"] = reviewer.requestConfig
        }
        let workerRequest = request
        let handle = WorkerHandle()
        worker = handle
        let run = RunLog()
        logs.append(run); selectedRun = run.id; activeRun = run.id
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let data = try JSONSerialization.data(withJSONObject: workerRequest)
                try runWorker(data, handle:handle) { event in
                        DispatchQueue.main.async {
                            guard activeRun == run.id, let index = logs.firstIndex(where: { $0.id == run.id }) else { return }
                            logs[index].record(event)
                        }
                    } onReply: { answer in
                        DispatchQueue.main.async {
                            guard activeRun == run.id else { return }
                            if let error = answer.error { append(error + " 可修改设置后发送“重试”。") }
                            else if let message = answer.message {
                                turns.append(Turn(user:false,text:message,document:answer.document.map { URL(fileURLWithPath:$0) }))
                                context.append(["role":"assistant","text":message])
                            }
                            finish()
                        }
                    }
            } catch {
                DispatchQueue.main.async {
                    guard activeRun == run.id else { return }
                    append("无法运行翻译任务：" + error.localizedDescription)
                    finish()
                }
            }
        }
    }

    func finish() {
        worker = nil
        activeRun = nil
        if !queue.isEmpty { process(queue.removeFirst()) }
    }

    private var canSend: Bool {
        attachment != nil || !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }

    private var composer: some View {
        VStack(alignment:.leading, spacing:12) {
            if let url = attachment {
                HStack(spacing:6) {
                    Button { preview=FileSelection(url:url) } label:{ Label(url.lastPathComponent,systemImage:"doc.text").lineLimit(1) }
                    Button { attachment=nil } label: { Image(systemName:"xmark.circle.fill").padding(4) }.help("移除待发附件").accessibilityLabel("移除待发附件")
                }.font(.caption).padding(7).background(Color.secondary.opacity(0.08)).cornerRadius(7)
            }
            ZStack(alignment:.topLeading) {
                if draft.isEmpty { Text("描述你的文档任务…").foregroundStyle(.tertiary).font(.system(size:15)).allowsHitTesting(false) }
                MessageInput(draft:$draft,submission:submission,send:send).focused($composing)
            }.frame(height:draft.contains("\n") || draft.count>64 ? 68:30)
            HStack(spacing:12) {
                Button(action:choose) { Image(systemName:"plus").font(.system(size:17)) }.help("添加 Word 或 PDF")
                Divider().frame(height:13)
                Button { settings=true } label: {
                    HStack(spacing:5){Image(systemName:"cpu"); Text(profiles.current.model.isEmpty ? "配置模型" : profiles.current.model).lineLimit(1); Image(systemName:"chevron.down").font(.caption2)}
                }.foregroundStyle(.secondary)
                if profiles.current.effortChoices.count > 1 {
                    ThinkingEffortPicker(profile:$profiles.items[profiles.index]).controlSize(.small)
                }
                Spacer()
                if busy {
                    Button("排队") { submit(enqueue:true) }.disabled(!canSend).help("等当前任务结束后再处理")
                    Button { interrupt(); queue.removeAll() } label: { Image(systemName:"stop.circle") }
                        .help("停止当前任务与待发队列")
                }
                Button(action:send) {
                    Image(systemName:"arrow.up").font(.system(size:14,weight:.bold)).foregroundStyle(Color(nsColor:.windowBackgroundColor))
                        .frame(width:30,height:30).background(canSend ? Color.primary : Color.secondary.opacity(0.45)).clipShape(Circle())
                }.disabled(!canSend).keyboardShortcut(.return,modifiers:.command).help(busy ? "打断当前任务，按这条消息继续" : "回车发送 · Shift＋回车换行")
            }
        }.buttonStyle(.plain).padding(15).background(RoundedRectangle(cornerRadius:17).fill(Color(nsColor:.textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius:17).stroke(Color.secondary.opacity(composing ? 0.47:0.25)))
        .shadow(color:.black.opacity(0.055),radius:5,y:2)
    }

    private var welcome: some View {
        VStack(spacing:20) {
            Image(systemName:"doc.on.doc").font(.system(size:27,weight:.light)).frame(width:56,height:56).background(RoundedRectangle(cornerRadius:15).fill(Color.secondary.opacity(0.09)))
            Text("想怎样处理这份文档？").font(.system(size:29,weight:.semibold)).tracking(-0.7)
            HStack(spacing:8) {
                ForEach(["PDF 翻成中文 Word","Word 转成 PDF"],id:\.self) { prompt in
                    Button { draft = prompt == "Word 转成 PDF" ? "把 Word 转成 PDF" : "帮我翻译成中文 Word 格式"; composing=true }
                    label: { HStack(spacing:7){Image(systemName:prompt.hasPrefix("PDF") ? "character.book.closed" : "arrow.left.arrow.right");Text(prompt)}.font(.system(size:12)).padding(.horizontal,11).padding(.vertical,7).overlay(Capsule().stroke(Color.secondary.opacity(0.25))) }
                    .buttonStyle(.plain)
                }
            }.foregroundStyle(.secondary)
        }
    }

    func removeAttachment(from turn: Turn) {
        guard turn.user, let index = turns.firstIndex(where: { $0.id == turn.id }) else { return }
        if turns[index].text.isEmpty { turns.remove(at:index) }
        else { turns[index].document = nil }
        if let row = context.firstIndex(where: { $0["turn"] == turn.id.uuidString }) {
            if turn.text.isEmpty { context.remove(at:row) }
            else { context[row]["text"] = turn.text }
        }
        if currentFileTurn == turn.id {
            currentFile = nil
            currentFileTurn = nil
        }
    }

    private func message(_ turn: Turn) -> some View {
        HStack(alignment:.top) {
            if turn.user { Spacer(minLength:36) }
            VStack(alignment:.leading,spacing:8) {
                if !turn.text.isEmpty {
                    Text(turn.text).font(.system(size:14)).lineSpacing(3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                if let url=turn.document {
                    HStack(spacing:6) {
                    Button { preview=FileSelection(url:url) } label:{
                        HStack(spacing:9) {
                            Image(systemName:"doc.text")
                            VStack(alignment:.leading,spacing:2) {
                                Text(url.lastPathComponent).lineLimit(1)
                                Text(turn.user ? "原稿" : "结果文件").font(.caption).foregroundStyle(.secondary)
                            }
                            Image(systemName:"eye").foregroundStyle(.secondary)
                        }.padding(8).overlay(RoundedRectangle(cornerRadius:8).stroke(Color.secondary.opacity(0.22)))
                    }.buttonStyle(.plain).help("预览文件")
                    if turn.user {
                        Button { removeAttachment(from:turn) } label:{ Image(systemName:"xmark.circle").padding(5) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("从此消息移除附件").accessibilityLabel("从此消息移除附件")
                    }
                    }
                }
            }.padding(.horizontal,turn.user ? 12:0).padding(.vertical,turn.user ? 7:0).background(turn.user ? Color.secondary.opacity(0.095):.clear).cornerRadius(14)
            if !turn.user { Spacer(minLength:24) }
        }
    }

    private var inspector: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack { Text("调用调试").font(.headline); Spacer(); Button { debug=false } label:{Image(systemName:"xmark")}.buttonStyle(.plain) }
            if !logs.isEmpty {
                Picker("请求",selection:$selectedRun) {
                    ForEach(Array(logs.enumerated()),id:\.element.id) { n,r in Text("请求 "+String(n+1)+" · "+r.started.formatted(date:.omitted,time:.standard)).tag(Optional(r.id)) }
                }.labelsHidden()
            }
            if let run=logs.first(where:{$0.id==selectedRun}) {
                if run.interrupted { Text("已中断").foregroundStyle(.secondary) }
                Text("模型请求  "+String(run.steps.filter{$0.kind=="model"}.count)).font(.caption.monospaced()).foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        ForEach(run.steps) { step in
                            HStack(alignment:.top,spacing:9) {
                                Image(systemName:step.state=="running" ? "clock" : step.state=="failed" ? "exclamationmark.circle.fill" : step.state=="cancelled" ? "stop.circle" : "checkmark.circle")
                                    .foregroundStyle(step.state=="failed" ? Color.red : step.state=="running" ? Color.orange : Color.secondary)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(step.title).font(.system(size:12,weight:.medium))
                                    Text(step.kind+" · "+(step.state=="running" ? "运行中" : String(format:"%.2f s",step.seconds))).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    if step.request != nil {
                                        Button("请求与响应") { detailID=step.id }.buttonStyle(.link)
                                    }
                                    if !step.detail.isEmpty { Text(step.detail).font(.caption).foregroundStyle(.red) }
                                }
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            } else { Text("发送文档任务后，在这里查看实际调用记录。").font(.callout).foregroundStyle(.secondary) }
            Spacer(minLength:0)
        }.padding(16).frame(width:215).background(Color(nsColor:.controlBackgroundColor))
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Button { showSidebar.toggle() } label:{Image(systemName:"sidebar.left")}.help("显示或隐藏会话列表")
                Text(title).font(.system(size:13,weight:.semibold)).lineLimit(1); Spacer()
                Button { glossaryOpen=true } label:{ Label("术语库",systemImage:"character.book.closed").font(.system(size:12)) }
                Button { debug.toggle() } label:{ Label("调用调试",systemImage:"terminal").font(.system(size:12,weight:.medium))
                        .padding(.horizontal,9).padding(.vertical,5).background(debug ? Color.secondary.opacity(0.16):.clear).cornerRadius(6) }
            }.buttonStyle(.plain).padding(.horizontal,18).frame(height:44)
            Divider()
            HStack(spacing:0) {
                VStack(spacing:0) {
                    if turns.isEmpty { Spacer(); welcome; Spacer() }
                    else {
                        ScrollViewReader { reader in
                            ScrollView { LazyVStack(alignment:.leading,spacing:15) {
                                ForEach(turns) { turn in message(turn).id(turn.id) }
                            }.padding(.vertical,18).padding(.horizontal,22).frame(maxWidth:820).frame(maxWidth:.infinity) }
                            .onChange(of:turns.count) { _ in if let id=turns.last?.id { reader.scrollTo(id,anchor:.bottom) } }
                        }
                    }
                    if let run = logs.last, run.id == activeRun, let activity = run.activity {
                        HStack(spacing:7) {
                            ProgressView().controlSize(.small)
                            Text(activity).foregroundStyle(.secondary)
                            Spacer()
                        }.padding(.horizontal,22).padding(.bottom,8).frame(maxWidth:820)
                    }
                    if !queue.isEmpty {
                        ScrollView {
                            VStack(alignment:.leading,spacing:4) {
                                ForEach(queue) { pending in
                                    HStack {
                                        Image(systemName:"clock")
                                        Text("待发送 · " + [pending.attachment?.lastPathComponent, pending.text].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · ")).lineLimit(1)
                                        Spacer()
                                        Button { queue.removeAll{$0.id == pending.id} } label:{ Image(systemName:"xmark.circle") }.help("取消这条待发消息")
                                    }.font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.frame(height:min(CGFloat(queue.count)*24,72)).padding(.horizontal,22).frame(maxWidth:820)
                    }
                    composer.padding(.horizontal,22).padding(.bottom,20).frame(maxWidth:820)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                if debug { Divider(); inspector }
            }
        }.background(Color(nsColor:.textBackgroundColor))
        .overlay(RoundedRectangle(cornerRadius:10).stroke(dragging ? Color.accentColor : .clear,lineWidth:3).allowsHitTesting(false))
        .onDrop(of:[UTType.fileURL.identifier],isTargeted:$dragging) { items in
            guard let item=items.first else { return false }
            item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { data,_ in
                if let data=data, let url=URL(dataRepresentation:data,relativeTo:nil) {
                    DispatchQueue.main.async { attach(url) }
                }
            }; return true
        }.sheet(isPresented:$settings) { SettingsPane() }
        .sheet(item:$preview) { file in FilePreview(url:file.url) }
        .sheet(isPresented:$glossaryOpen) { GlossaryPane(library:library) }
        .sheet(isPresented:Binding(get:{ detailID != nil },set:{ if !$0 { detailID=nil } })) {
            if let step=logs.first(where:{$0.id==selectedRun})?.steps.first(where:{$0.id==detailID}) {
                TraceDetails(step:step)
            }
        }
    }
}

struct TraceDetails: View {
    let step: TraceStep
    @State private var response=false
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack { Text(step.title).font(.title2.bold()); Spacer(); Button("完成"){dismiss()} }
            Text([step.httpStatus.map{"HTTP "+String($0)}, step.state, String(format:"%.2f s",step.seconds)].compactMap{$0}.joined(separator:" · ")).foregroundStyle(.secondary)
            Picker("内容",selection:$response) { Text("请求").tag(false); Text("响应").tag(true) }.pickerStyle(.segmented)
            ScrollView { Text(response ? (step.response ?? (step.state=="running" ? "等待响应…" : "无响应正文")) : (step.request ?? ""))
                .font(.system(size:12,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(10) }
                .background(Color(nsColor:.textBackgroundColor)).cornerRadius(8)
        }.padding(20).frame(minWidth:600,idealWidth:700,minHeight:420,idealHeight:520)
    }
}

struct Conversation: Identifiable {
    let id = UUID()
    var title = "新对话"
}

struct Workspace: View {
    @State private var rooms = [Conversation()]
    @State private var selected: UUID?
    @State private var sidebar = true
    var active: UUID? { selected ?? rooms.first?.id }
    var body: some View {
        HStack(spacing:0) {
            if sidebar {
                VStack(alignment:.leading,spacing:18) {
                    Label("译稿",systemImage:"command").font(.system(size:18,weight:.semibold)).padding(.vertical,8)
                    Button {
                        let room=Conversation(); rooms.insert(room,at:0); selected=room.id
                    } label:{ HStack { Image(systemName:"square.and.pencil"); Text("新建对话"); Spacer(); Text("⌘N").foregroundStyle(.secondary) } }
                    .buttonStyle(.plain).keyboardShortcut("n").padding(.horizontal,5)
                    Divider()
                    Text("会话").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    ScrollView { VStack(spacing:3) {
                        ForEach(rooms) { room in
                            Button { selected=room.id } label:{
                                HStack { Image(systemName:"bubble.left").font(.caption); Text(room.title).lineLimit(1); Spacer() }
                                .padding(8).background(room.id==active ? Color.secondary.opacity(0.14):.clear).cornerRadius(7)
                            }.buttonStyle(.plain)
                        }
                    } }
                }.padding(13).frame(width:166).background(Color(nsColor:.controlBackgroundColor))
                Divider()
            }
            ZStack {
                ForEach($rooms) { $room in
                    Chat(title:$room.title,showSidebar:$sidebar).opacity(room.id==active ? 1:0)
                        .allowsHitTesting(room.id==active).accessibilityHidden(room.id != active)
                }
            }
        }.frame(minWidth:790,minHeight:470)
    }
}

@main struct YiGao: App {
    @StateObject private var library=TermLibrary()
    @StateObject private var profiles=Profiles()
    init() { _ = SessionModel.current; NSApplication.shared.setActivationPolicy(.regular); NSApplication.shared.activate(ignoringOtherApps:true) }
    var body: some Scene { WindowGroup("译稿"){ Workspace().environmentObject(profiles).environmentObject(library) }.defaultSize(width:980,height:650) }
}
