import SwiftUI

struct GlossaryEntry: Codable, Identifiable {
    var id = UUID()
    var source = ""
    var translation = ""
    var language = ""
}
final class TermLibrary: ObservableObject {
    @Published private(set) var entries: [GlossaryEntry]
    private let path: URL
    init() {
        path = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("YiGao/glossary.json")
        entries = (try? JSONDecoder().decode([GlossaryEntry].self,from:Data(contentsOf:path))) ?? []
    }
    func save(_ rows: [GlossaryEntry]) throws {
        try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(rows).write(to:path,options:.atomic)
        entries=rows
    }
}
struct GlossaryPane: View {
    @ObservedObject var library: TermLibrary
    @State private var rows: [GlossaryEntry]
    @State private var error = ""
    @Environment(\.dismiss) var dismiss
    init(library:TermLibrary) {
        self.library=library
        _rows=State(initialValue:library.entries)
    }
    func save() {
        let clean=rows.filter { !$0.source.isEmpty || !$0.translation.isEmpty || !$0.language.isEmpty }
        var identities=Set<String>()
        for row in clean {
            let source=row.source.trimmingCharacters(in:.whitespacesAndNewlines)
            if source.isEmpty || row.translation.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                error="请填写每一行的原词和指定译法。"; return
            }
            if !identities.insert(source.lowercased()+"\n"+row.language.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()).inserted {
                error="同一目标语言下已有这个原词。";return
            }
        }
        do {try library.save(clean); dismiss()} catch {self.error=error.localizedDescription}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {Text("自定义术语库").font(.title2.bold());Spacer();Button("添加词条"){rows.append(GlossaryEntry())}}
            Text("按原词和目标语言匹配译法。目标语言留空时，适用于所有语言。").font(.callout).foregroundStyle(.secondary)
            ScrollView { VStack(spacing:9) {
                ForEach($rows) { $row in HStack {
                    TextField("原词",text:$row.source)
                    TextField("指定译法",text:$row.translation)
                    TextField("目标语言",text:$row.language).frame(width:90)
                    Button {let id=row.id; rows.removeAll{$0.id==id}} label:{Image(systemName:"minus.circle")}
                } }
            } }.frame(minHeight:150)
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
            HStack {Spacer(); Button("取消"){dismiss()}; Button("保存",action:save).keyboardShortcut(.defaultAction)}
        }.textFieldStyle(.roundedBorder).padding(22).frame(width:620,height:350)
    }
}
