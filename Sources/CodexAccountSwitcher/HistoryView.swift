import SwiftUI
import SwitcherCore

struct HistoryView: View {
    @ObservedObject var manager: AccountManager
    @State var owner: Int
    @State private var archived = false
    @State private var query = ""
    @State private var jump:HistoryHit?
    @State private var rows: [LocalConversation] = []
    @State private var selection: String?
    @State private var loading = true
    @State private var error: String?
    @State private var pending = Set<String>()
    @State private var loadedKey = ""
    @State private var scanning = false
    @State private var revision = 0

    @State private var titles:[String:TitleRecord] = [:]
    @State private var showTitles = true
    @State private var processing = false
    @State private var progress = ""
    @State private var job:Task<Void,Never>?
    @State private var proposed = ""
    @State private var editing:LocalConversation?

    private func display(_ row:LocalConversation) -> String {
        guard showTitles, let t = titles[row.id], t.updated == row.updated,
              !t.suggestion.isEmpty, t.suggestion != row.title else { return row.title }
        return t.suggestion
    }
    @Environment(\.colorScheme) private var scheme
    private func titleColor(_ row: LocalConversation) -> Color {
        guard let t = titles[row.id], !t.suggestion.isEmpty,
              display(row) == t.suggestion,
              row.title != t.suggestion || (t.written == row.title && t.original != row.title)
        else { return .primary }
        return scheme == .dark ? Color(red:0.73,green:0.70,blue:1) : Color(red:0.29,green:0.22,blue:0.72)
    }
    private func generate(_ values:[LocalConversation]) {
        guard let reader, let script = Bundle.main.url(forResource:"title_model",withExtension:"py") else { return }
        let store = TitleStore(reader:reader)
        manager.titlePreviewBusy = true
        processing = true
        job = Task { @MainActor in
            let engine = TitleEngine(script:script)
            var failed = 0
            for (index,row) in values.enumerated() {
                guard !Task.isCancelled else { return }
                progress = "本机整理 \(index+1)/\(values.count)"
                let work = Task.detached(priority:.utility) { try engine.generate(row,store:store) }
                let result = await withTaskCancellationHandler(operation:{ await work.result },onCancel:{work.cancel()})
                guard !Task.isCancelled else { return }
                if case .success(let record) = result, !record.suggestion.isEmpty { titles[row.id] = record }
                else { failed += 1 }
            }
            showTitles = true
            progress = failed == 0 ? "已生成本地建议" : "\(failed) 条未生成，保留原名"
            manager.titlePreviewBusy = false
            processing = false
        }
    }
    private func stop() {
        job?.cancel()
        job = nil
        manager.titlePreviewBusy = false
        processing = false
        progress = ""
    }
    private func rename(_ row:LocalConversation) {
        guard let reader else { return }
        let store = TitleStore(reader:reader)
        let value = proposed.trimmingCharacters(in:.whitespacesAndNewlines)
        editing = nil
        manager.titlePreviewBusy = true
        processing = true
        progress = "正在同步标题…"
        job = Task { @MainActor in
            let task = Task.detached { try store.sync(row,name:value) }
            let result = await task.result
            guard !Task.isCancelled else { return }
            manager.titlePreviewBusy = false
            processing = false
            if case .failure = result { progress = "同步未确认，请刷新后核对" }
            else { revision += 1 }
        }
    }

    private var reader: LocalConversations? { manager.reader(owner) }
    private var key: String { "\(owner)-\(archived)-\(revision)-\(reader?.identity ?? "")-\(reader?.home.path ?? "")" }
    private var filtered: [LocalConversation] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard loadedKey == key else { return [] }
        let rows = self.rows.sorted { a,b in
            if a.pin != nil || b.pin != nil { return (a.pin ?? Int.max) < (b.pin ?? Int.max) }
            return pending.contains(a.id) && !pending.contains(b.id)
        }
        if q.isEmpty { return rows }
        return rows.filter { row in
            [row.title,row.project,titles[row.id]?.original ?? "",titles[row.id]?.suggestion ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }
    private func reload() async {
        stop()
        let snapshot = key
        pending = []
        scanning = false
        titles = [:]
        selection = nil
        rows = []
        error = nil
        loading = true
        guard let reader else { error = "请先在菜单栏登录此账号"; loading = false; return }
        let archive = archived
        let work = Task.detached(priority:.userInitiated) { try reader.panelRows(archived:archive) }
        let result = await withTaskCancellationHandler(operation:{ await work.result },onCancel:{ work.cancel() })
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let values):
            guard snapshot == key else { return }
            loadedKey = snapshot
            rows = values
            if let hit = jump,hit.slot == owner,hit.identity == reader.identity,hit.archive == archive {
                selection = values.first(where:{$0.id == hit.row.id})?.id
            }
            jump = nil
            let store = TitleStore(reader:reader)
            for row in values { titles[row.id] = store.load(row) }
        case .failure(let e):
            error = e as? MeterError == .signedOut ? "登录已变化，请先核对账号" : "无法读取本地记录，请刷新"
        }
        loading = false
        guard !archive,!rows.isEmpty,TitleEngine.available,
              let script = Bundle.main.url(forResource:"title_model",withExtension:"py") else { return }
        scanning = true
        let engine = TitleEngine(script:script)
        var failed = 0
        for row in rows {
            guard !Task.isCancelled, snapshot == key else { return }
            let work = Task.detached(priority:.background) { try engine.pending(row,reader:reader) }
            let answer = await withTaskCancellationHandler(operation:{ await work.result },onCancel:{ work.cancel() })
            guard !Task.isCancelled, snapshot == key else { return }
            switch answer {
            case .success(true): pending.insert(row.id)
            case .failure: failed += 1
            default: break
            }
        }
        scanning = false
        if failed > 0 { error = "\(failed) 条未能判断待办" }
    }
    var body: some View {
        HSplitView {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜全部账号的标题、项目或正文",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                    }
                }.padding(7).background(.background,in:RoundedRectangle(cornerRadius:8))
                if !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    HistorySearch(manager:manager,term:query.trimmingCharacters(in:.whitespacesAndNewlines)) { hit in
                        jump = hit
                        editing = nil
                        query = ""
                        owner = hit.slot
                        archived = hit.archive
                        revision += 1
                    }
                } else {
                Picker("账号",selection:Binding(get:{owner},set:{owner = $0; archived = false; jump = nil})) {
                    ForEach(manager.slots.indices,id:\.self) { i in
                        Text(manager.slots[i].name + " · " + (manager.note(i) ?? manager.slots[i].reading?.quota.planType.map(Subscription.name) ?? "未登录")).tag(i)
                    }
                }.labelsHidden().pickerStyle(.menu)

                HStack {
                    Toggle("已归档",isOn:$archived).toggleStyle(.checkbox)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    else { Text("\(filtered.count) 条").foregroundStyle(.secondary).monospacedDigit() }
                    Button { revision += 1 } label: { Image(systemName:"arrow.clockwise") }
                        .buttonStyle(.borderless).help("刷新列表")
                }.font(.callout)
                HStack {
                    Toggle("建议标题",isOn:$showTitles).toggleStyle(.switch).controlSize(.mini)
                    Spacer()
                    if processing {
                        Button("停止整理") { stop() }.disabled(progress.hasPrefix("正在同步"))
                    } else {
                        Menu("本机整理") {
                            Button("最近 7 天") { generate(filtered.filter { $0.updated >= Date().addingTimeInterval(-604800) }) }
                            Button("当前列表") { generate(filtered) }
                            if let selected = filtered.first(where:{$0.id == selection}) {
                                Button("仅选中会话") { generate([selected]) }
                            }
                        }.fixedSize().disabled(manager.titleBusy || !TitleEngine.available || filtered.isEmpty)
                        .help(TitleEngine.available ? "使用本机模型生成建议，不自动写回 Codex" : "请先安装本机标题模型")
                    }
                }.font(.callout)
                if !archived && !TitleEngine.available { Text("本机模型不可用，暂未判断待办").font(.caption).foregroundStyle(.secondary) }
                if scanning { Text("本机正在判断待处理任务…").font(.caption).foregroundStyle(.secondary) }
                if !progress.isEmpty { Text(progress).font(.caption).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.secondary) }
                List(filtered,selection:$selection) { thread in
                    VStack(alignment:.leading,spacing:5) {
                        Text(verbatim:display(thread)).lineLimit(2).fontWeight(.medium).help(thread.title)
                            .foregroundStyle(selection == thread.id ? Color.primary : titleColor(thread))
                        HStack(spacing:5) {
                            if thread.pin != nil { Label("置顶",systemImage:"pin.fill").foregroundStyle(Color.accentColor).fixedSize() }
                            if pending.contains(thread.id) { Label("待处理",systemImage:"clock.fill").foregroundStyle(.orange).fixedSize().help("本机模型判断需要你跟进，仅供参考") }
                            if thread.automation { Image(systemName:"clock.arrow.circlepath") }
                            Text(verbatim:thread.project).lineLimit(1)
                            Spacer()
                            Text(thread.updated,format:.dateTime.month(.twoDigits).day(.twoDigits)).monospacedDigit()
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical,5).tag(thread.id)
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
            }
            }
            .padding(14).frame(minWidth:260,idealWidth:290,maxWidth:390)
            .background(.thinMaterial)
            VStack(spacing:0) {
                HStack(spacing:8) {
                    Label("本地对话",systemImage:"lock").fontWeight(.semibold)
                    Text("仅本机处理").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("打开 \(manager.slots[owner].name) 号窗口") { manager.switchAccount(owner) }
                        .disabled(reader == nil || manager.switching != nil)
                        .help("切换到该账号的 ChatGPT 窗口，不发送消息")
                }.padding(.horizontal,16).frame(height:58).fixedSize(horizontal:false,vertical:true)
                Divider()
                if !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView("选择左侧搜索结果",systemImage:"magnifyingglass",description:Text("点击后切换到对应账号并打开对话"))
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if let row = filtered.first(where:{$0.id == selection}), let reader {
                    if !row.historical, let record = titles[row.id] {
                        HStack {
                            if let original = record.original, record.written == row.title, original != row.title {
                                Text("原名 · " + original).lineLimit(1).help(original)
                                Spacer()
                                Button("恢复原名") { proposed = original; editing = row }
                            }
                            if !record.suggestion.isEmpty, record.suggestion != row.title, record.updated == row.updated {
                                Text((showTitles ? "原名 · " + row.title : "建议 · " + record.suggestion)).lineLimit(1)
                                Spacer()
                                Button("同步到 Codex…") { proposed = record.suggestion; editing = row }
                            }
                        }.disabled(processing || manager.titleBusy).font(.callout).padding(.horizontal,16).padding(.top,8)
                    }
                    ConversationView(thread:row,reader:reader,title:display(row), titleColor:titleColor(row)).id(key + row.id)
                } else {
                    ContentUnavailableView(loading ? "正在读取本机对话" : (filtered.isEmpty ? "没有匹配的对话" : "选择左侧对话"),
                        systemImage:"text.bubble",description:Text("仅显示该账号可见的 Codex 本地记录"))
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }.frame(minWidth:440,maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        }
        .frame(minWidth:740,minHeight:460)
        .onDisappear { stop() }
        .sheet(item:$editing) { row in
            VStack(alignment:.leading,spacing:12) {
                Text("修改 Codex 侧栏标题").font(.headline)
                Text("当前 · " + row.title).foregroundStyle(.secondary)
                TextField("新标题",text:$proposed)
                HStack {
                    Spacer()
                    Button("取消") { editing = nil }
                    Button("确认修改") { rename(row) }.keyboardShortcut(.defaultAction)
                        .disabled(manager.titleBusy || proposed.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || proposed == row.title || proposed.count > 160)
                }
            }.padding(20).frame(width:440)
        }
        .onChange(of:manager.titleRevision) { _,_ in revision += 1 }
        .task(id:key) { await reload() }
        .onChange(of:owner) { _,_ in query = ""; editing = nil }
    }
}

private struct ConversationView: View {
    let thread:LocalConversation
    let reader:LocalConversations
    let title:String
    let titleColor:Color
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
            LazyVStack(alignment:.leading,spacing:24) {
                Text(verbatim:title).font(.title3.bold()).foregroundStyle(titleColor).textSelection(.enabled)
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
                        TranscriptBody(source:line.text)
                    }
                    .padding(line.fromUser ? 12 : 0)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .background(line.fromUser ? Color.accentColor.opacity(0.07) : .clear,in:RoundedRectangle(cornerRadius:10))
                }
            }.padding(20)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).task { await load() }
    }
}
