import SwiftUI
import SwitcherCore

struct HistoryView: View {
    @ObservedObject var manager: AccountManager
    @State var owner: Int
    @State private var archived = false
    @State private var query = ""
    @State private var rows: [LocalConversation] = []
    @State private var selection: String?
    @State private var loading = true
    @State private var error: String?
    @State private var revision = 0

    private var reader: LocalConversations? { manager.reader(owner) }
    private var key: String { "\(owner)-\(archived)-\(revision)-\(reader?.identity ?? "")-\(reader?.home.path ?? "")" }
    private var filtered: [LocalConversation] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if q.isEmpty { return rows }
        return rows.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.project.localizedCaseInsensitiveContains(q) }
    }
    private func reload() async {
        selection = nil
        rows = []
        error = nil
        loading = true
        guard let reader else { error = "请先在菜单栏登录此账号"; loading = false; return }
        let archive = archived
        let work = Task.detached(priority:.userInitiated) { try reader.list(archived:archive) }
        let result = await withTaskCancellationHandler(operation:{ await work.result },onCancel:{ work.cancel() })
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let values): rows = values
        case .failure(let e):
            error = e as? MeterError == .signedOut ? "登录已变化，请先核对账号" : "无法读取本地记录，请刷新"
        }
        loading = false
    }
    var body: some View {
        HSplitView {
            VStack(alignment:.leading,spacing:11) {
                Picker("账号",selection:$owner) {
                    ForEach(manager.slots.indices,id:\.self) { i in
                        Text(manager.slots[i].name + " · " + (manager.slots[i].reading?.quota.planType.map(Subscription.name) ?? "未登录")).tag(i)
                    }
                }.labelsHidden().pickerStyle(.segmented)
                TextField("搜索标题或项目",text:$query).textFieldStyle(.roundedBorder)
                HStack {
                    Toggle("已归档",isOn:$archived).toggleStyle(.checkbox)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    else { Text("\(filtered.count) 条").foregroundStyle(.secondary).monospacedDigit() }
                    Button { revision += 1 } label: { Image(systemName:"arrow.clockwise") }
                        .buttonStyle(.borderless).help("刷新列表")
                }.font(.callout)
                if let error { Text(error).foregroundStyle(.secondary) }
                List(filtered,selection:$selection) { thread in
                    VStack(alignment:.leading,spacing:5) {
                        Text(verbatim:thread.title).lineLimit(2).fontWeight(.medium)
                        HStack(spacing:5) {
                            if thread.automation { Image(systemName:"clock.arrow.circlepath") }
                            Text(verbatim:thread.project).lineLimit(1)
                            Spacer()
                            Text(thread.updated,format:.dateTime.month(.twoDigits).day(.twoDigits)).monospacedDigit()
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical,5).tag(thread.id)
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
            }
            .padding(14).frame(minWidth:260,idealWidth:290,maxWidth:390)
            .background(.thinMaterial)
            VStack(spacing:0) {
                HStack(spacing:8) {
                    Label("本地对话",systemImage:"lock").fontWeight(.semibold)
                    Text("只读 · 问题和回复").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("打开 \(manager.slots[owner].name) 号窗口") { manager.switchAccount(owner) }
                        .disabled(reader == nil || manager.switching != nil)
                        .help("切换到该账号的 ChatGPT 窗口，不发送消息")
                }.padding(16)
                Divider()
                if let row = filtered.first(where:{$0.id == selection}), let reader {
                    ConversationView(thread:row,reader:reader).id(key + row.id)
                } else {
                    ContentUnavailableView(loading ? "正在读取本机对话" : (filtered.isEmpty ? "没有匹配的对话" : "选择左侧对话"),
                        systemImage:"text.bubble",description:Text("仅显示该账号可见的 Codex 本地记录"))
                }
            }.frame(minWidth:440,maxWidth:.infinity,maxHeight:.infinity)
        }
        .frame(minWidth:740,minHeight:460)
        .task(id:key) { await reload() }
        .onChange(of:owner) { _,_ in query = "" }
    }
}

private struct ConversationView: View {
    let thread:LocalConversation
    let reader:LocalConversations
    @State private var lines = [LocalMessage]()
    @State private var loading = true
    @State private var cursor: String?
    @State private var failed = false

    private func load() async {
        loading = true
        failed = false
        let (r,t,c) = (reader,thread,cursor)
        let result = await Task.detached(priority:.userInitiated) { try r.page(t,cursor:c) }.result
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let (more,next)): lines = more + lines; cursor = next
        case .failure: failed = true
        }
        loading = false
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:18) {
                Text(verbatim:thread.title).font(.title3.bold()).textSelection(.enabled)
                if loading { ProgressView().controlSize(.small) }
                else if failed {
                    Text("无法读取此对话，请核对登录后重试。").foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                } else if cursor != nil {
                    Button("加载更早的对话") { Task { await load() } }
                } else if lines.isEmpty { Text("这条记录没有可预览的文字。").foregroundStyle(.secondary) }
                ForEach(lines) { line in
                    VStack(alignment:.leading,spacing:6) {
                        Text(line.fromUser ? "我" : "Codex").font(.callout.bold())
                            .foregroundStyle(line.fromUser ? Color.accentColor : Color.secondary)
                        Text(verbatim:line.text).textSelection(.enabled).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                    }
                    .padding(line.fromUser ? 12 : 0)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .background(line.fromUser ? Color.accentColor.opacity(0.07) : .clear,in:RoundedRectangle(cornerRadius:10))
                }
            }.padding(20)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).task { await load() }
    }
}
