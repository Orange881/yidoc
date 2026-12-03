import SwiftUI

enum KeyAuth: String, Codable, CaseIterable {
    case bearer, header, none
    var label: String {
        switch self { case .bearer: return "Bearer Token"; case .header: return "自定义请求头"; case .none: return "无认证" }
    }
}
enum ProviderPreset: String, CaseIterable {
    case deepseek = "DeepSeek", kimi = "Kimi", hunyuan = "腾讯混元", openai = "OpenAI", custom = "自定义"
    var profile: Profile {
        switch self {
        case .deepseek: return Profile(endpoint:"https://api.deepseek.com/v1",model:"deepseek-v4-flash")
        case .kimi: return Profile(endpoint:"https://api.moonshot.cn/v1",model:"kimi-k3.1-pro")
        case .hunyuan: return Profile(endpoint:"https://tokenhub.tencentmaas.com/v1",model:"hy3")
        case .openai: return Profile(endpoint:"https://api.openai.com/v1",model:"gpt-5-mini")
        case .custom: return Profile()
        }
    }
}

struct KeySlot: Identifiable, Codable {
    var id = UUID()
    var label = "Key 1"
    var secret = ""
    var auth = KeyAuth.bearer
    var header = "X-API-Key"
    enum CodingKeys: String, CodingKey { case id, label, auth, header, secret }
    init(label: String = "Key 1", secret: String = "") {
        self.label=label; self.secret=secret
    }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        id = try fields.decode(UUID.self,forKey:.id)
        label = try fields.decode(String.self,forKey:.label)
        secret = try fields.decodeIfPresent(String.self,forKey:.secret) ?? ""
        auth = try fields.decodeIfPresent(KeyAuth.self,forKey:.auth) ?? .bearer
        header = try fields.decodeIfPresent(String.self,forKey:.header) ?? "X-API-Key"
    }
}
enum ThinkingEffort: String, Codable {
    case automatic, none, noThink = "no_think", minimal, low, medium, high, max
    var label: String {
        switch self {
        case .automatic: return "模型默认"
        case .none, .noThink: return "关闭"
        case .minimal: return "最低"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        case .max: return "最高"
        }
    }
}

struct Profile: Identifiable, Codable {
    var id = UUID()
    var endpoint: String
    var model: String
    var visualReviewer: UUID?
    var thinkingEffort: ThinkingEffort?
    var effortChoices: [ThinkingEffort] {
        switch model.lowercased().split(separator:"/").last {
        case "deepseek-flash", "deepseek-v4-flash", "deepseek-v4-pro": return [.automatic, .none, .low, .high, .max]
        case "kimi-k3.1-pro", "kimi-k3.1-pro-highspeed": return [.automatic, .low, .high, .max]
        case "hy3": return [.automatic, .noThink, .low, .high]
        case "hy4", "hy4-flash", "hy4-preview": return [.automatic, .noThink, .high]
        case "gpt-5", "gpt-5-mini", "gpt-5-nano": return [.automatic, .minimal, .low, .medium, .high]
        default: return [.automatic]
        }
    }
    var effectiveEffort: ThinkingEffort {
        guard let effort = thinkingEffort, effortChoices.contains(effort) else { return .automatic }
        return effort
    }
    var keys: [KeySlot]
    var active: UUID
    init(endpoint: String = "http://127.0.0.1:11434/v1", model: String = "") {
        self.endpoint = endpoint
        self.model = model
        let slot = KeySlot()
        keys = [slot]; active = slot.id
    }
    var requestConfig: [String:String] {
        let slot = credential
        var config = ["model":model, "endpoint":endpoint, "key":slot?.auth == KeyAuth.none ? "" : slot?.secret ?? "",
                "keyLabel":slot?.label ?? "", "authMode":(slot?.auth ?? .bearer).rawValue,
                "authHeader":slot?.header ?? "X-API-Key"]
        if effectiveEffort != .automatic { config["reasoning_effort"] = effectiveEffort.rawValue }
        return config
    }
    var credential: KeySlot? { keys.first { $0.id == active } }
}
final class Profiles: ObservableObject {
    @Published var items: [Profile] { didSet { store.set(try? JSONEncoder().encode(items), forKey:"modelProfiles") } }
    @Published var active: UUID { didSet { store.set(active.uuidString, forKey:"activeProfile") } }
    let store: UserDefaults
    var index: Int { items.firstIndex { $0.id == active } ?? 0 }
    var current: Profile { items[index] }
    init(store: UserDefaults = .standard, session: SessionModel? = SessionModel.current) {
        self.store = store
        var list = store.data(forKey:"modelProfiles").flatMap { try? JSONDecoder().decode([Profile].self,from:$0) } ?? []
        if list.isEmpty { list = [Profile(endpoint: store.string(forKey:"endpoint") ?? "http://127.0.0.1:11434/v1", model: store.string(forKey:"model") ?? "")] }
        var selected = UUID(uuidString:store.string(forKey:"activeProfile") ?? "") ?? list[0].id
        if let s = session {
            let i: Int
            if let match = list.firstIndex(where:{$0.endpoint == s.endpoint && $0.model == s.model}) { i = match }
            else { i = list.count; list.append(Profile(endpoint:s.endpoint,model:s.model)) }
            let k = list[i].keys.firstIndex(where:{$0.id == list[i].active}) ?? 0
            list[i].keys[k].secret = s.key; selected = list[i].id
            store.set(try? JSONEncoder().encode(list), forKey:"modelProfiles")
            store.set(selected.uuidString, forKey:"activeProfile")
        }
        items = list
        active = list.contains(where:{$0.id == selected}) ? selected : list[0].id
    }
}

struct ThinkingEffortPicker: View {
    @Binding var profile: Profile
    var body: some View {
        Picker("思考强度", selection: Binding(get: { profile.effectiveEffort }, set: { profile.thinkingEffort = $0 })) {
            ForEach(profile.effortChoices, id: \.self) { effort in Text(effort.label).tag(effort) }
        }.fixedSize().help("设置这个模型下次处理消息时的思考强度")
    }
}

struct SettingsPane: View {
    @EnvironmentObject var profiles: Profiles
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let i = profiles.index
        VStack(alignment:.leading,spacing:14) {
            HStack { Text("模型与密钥").font(.title2.bold()); Spacer()
                Menu("添加模型") {
                    ForEach(ProviderPreset.allCases,id:\.self) { provider in
                        Button(provider.rawValue) { let p=provider.profile; profiles.items.append(p); profiles.active=p.id }
                    }
                }.fixedSize()
            }
            Picker("当前模型",selection:$profiles.active) {
                ForEach(profiles.items) { p in Text(p.model.isEmpty ? "未命名模型" : p.model).tag(p.id) }
            }
            TextField("API 基础地址",text:Binding(get:{profiles.items[i].endpoint},set:{ value in
                if profiles.items[i].endpoint != value {
                    for j in profiles.items[i].keys.indices { profiles.items[i].keys[j].secret = "" }
                    profiles.items[i].endpoint=value
                }
            }))
            TextField("模型 ID",text:$profiles.items[i].model)
            Picker("逐页看图审校", selection:$profiles.items[i].visualReviewer) {
                Text("仅本地检查").tag(nil as UUID?)
                ForEach(profiles.items) { p in Text(p.model.isEmpty ? "未命名模型" : p.model).tag(Optional(p.id)) }
            }.help("请选择支持图片输入的模型。原稿和译稿的页面图片将发送给此模型。")
            if profiles.current.effortChoices.count > 1 { ThinkingEffortPicker(profile:$profiles.items[i]) }
            Divider()
            HStack { Text("本模型的密钥").font(.headline); Spacer()
                Button("添加 Key") { let k=KeySlot(label:"Key "+String(profiles.items[i].keys.count+1)); profiles.items[i].keys.append(k); profiles.items[i].active=k.id }
            }
            ScrollView {
                VStack(spacing:9) {
                    ForEach($profiles.items[i].keys) { $k in VStack(alignment:.leading,spacing:6) { HStack {
                        Button { profiles.items[i].active=k.id } label:{Image(systemName:k.id==profiles.items[i].active ? "largecircle.fill.circle":"circle")}.buttonStyle(.plain).help("使用此 Key")
                        TextField("名称",text:$k.label).frame(width:90)
                        if k.auth != .none { SecureField("API 密钥",text:$k.secret) } else { Spacer() }
                        Button { let removed=k.id; profiles.items[i].keys.removeAll{$0.id==removed}; if profiles.items[i].active==removed {profiles.items[i].active=profiles.items[i].keys[0].id} } label:{ Image(systemName:"minus.circle") }.disabled(profiles.items[i].keys.count<2)
                    }
                    HStack {
                        Picker("认证方式",selection:$k.auth) {
                            ForEach(KeyAuth.allCases,id:\.self) { mode in Text(mode.label).tag(mode) }
                        }.fixedSize()
                        if k.auth == .header { TextField("请求头名称，如 X-API-Key",text:$k.header) }
                    }
                    Divider()
                    } }
                }
            }.frame(height:175)
            Text("密钥自动保存在此 Mac 的用户偏好中。清空输入框即可移除已保存的密钥。").foregroundStyle(.secondary).font(.caption)
            HStack { Button("删除当前模型") { let id=profiles.active; profiles.active=profiles.items.first{$0.id != id}!.id; profiles.items.removeAll{$0.id==id}; for j in profiles.items.indices where profiles.items[j].visualReviewer == id { profiles.items[j].visualReviewer=nil } }.disabled(profiles.items.count<2)
                Spacer(); Button("完成"){ dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width:540)
    }
}
