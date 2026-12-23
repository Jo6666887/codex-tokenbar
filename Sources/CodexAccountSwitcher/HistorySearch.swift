import SwiftUI
import SwitcherCore

struct HistoryHit:Identifiable {
    let slot:Int
    let identity:String
    let row:LocalConversation
    let archive:Bool
    let excerpt:String
    let exact:Bool
    let matched:String
    var id:String { String(slot)+row.id }
}

struct HistorySearch:View {
    @ObservedObject var manager:AccountManager
    let term:String
    let choose:(HistoryHit)->Void
    @State private var hits = [HistoryHit]()
    @State private var busy = true
    @State private var associating = false
    @State private var notice = ""
    @State private var incomplete = false
    @State private var completed = ""
    private var key:String { term+"|"+manager.slots.indices.map{manager.reader($0)?.identity ?? "-"}.joined(separator:",") }
    private static func find(_ term:String,_ readers:[(Int,LocalConversations)],alternatives:[String] = []) throws -> ([HistoryHit],Bool,[String]) {
        var results = [HistoryHit]()
        var failed = false
        var names = [String]()
        var terms = alternatives.isEmpty ? [term] : alternatives
        let half = String(term.prefix(term.count/2))
        if alternatives.isEmpty && half.count >= 4 && half+half == term { terms.append(half) }
        for (slot,reader) in readers {
            for archive in [false,true] {
                try Task.checkCancellation()
                guard let rows = try? reader.panelRows(archived:archive) else { failed = true; continue }
                let store = TitleStore(reader:reader)
                for row in rows {
                    try Task.checkCancellation()
                    let record = store.load(row)
                    names.append(String((record?.suggestion.isEmpty == false ? record!.suggestion : row.title).prefix(90)))
                    let body = try? reader.searchText(row)
                    if body == nil { failed = true }
                    let sources = [row.title,row.project,record?.original ?? "",record?.suggestion ?? ""] + (body ?? [])
                    for word in terms {
                        guard let text = sources.first(where:{$0.localizedCaseInsensitiveContains(word)}),
                              let match = text.range(of:word,options:.caseInsensitive) else { continue }
                        let snippet = String(text[..<match.lowerBound].suffix(22))+String(text[match.lowerBound...].prefix(65))
                        results.append(HistoryHit(slot:slot,identity:reader.identity,row:row,archive:archive,excerpt:snippet.split(whereSeparator:{$0.isWhitespace}).joined(separator:" "),exact:word == term,matched:word))
                        break
                    }
                }
            }
        }
        return (results.sorted { a,b in
            if a.exact != b.exact { return a.exact }
            if (a.row.pin != nil) != (b.row.pin != nil) { return a.row.pin != nil }
            return a.row.updated > b.row.updated
        },failed,names)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            if busy || completed != key {
                HStack { ProgressView().controlSize(.small); Text(associating ? "未直接命中，正在本机联想…" : "正在搜索所有账号…") }
                Spacer()
            } else {
                Text("全部账号 · 含归档 · "+String(hits.count)+" 条").foregroundStyle(.secondary)
                if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
                if incomplete { Text("部分记录暂时无法搜索").foregroundStyle(.orange) }
                if hits.isEmpty { Text("没有匹配的对话").foregroundStyle(.secondary); Spacer() }
                List(hits) { hit in
                    Button {
                        guard manager.reader(hit.slot)?.identity == hit.identity else { return }
                        choose(hit)
                    } label:{
                        VStack(alignment:.leading,spacing:5) {
                            HStack {
                                Text(manager.slots[hit.slot].name+" 号").bold().foregroundStyle(Color.accentColor)
                                if hit.row.pin != nil { Image(systemName:"pin.fill") }
                                if hit.archive { Text("已归档") }
                                if !hit.exact { Text(associating ? "联想 · "+hit.matched : "近似匹配").lineLimit(1).foregroundStyle(.orange) }
                                Spacer()
                                Text(hit.row.updated,style:.date)
                            }.font(.caption)
                            Text(verbatim:hit.row.title).lineLimit(2).fontWeight(.medium)
                            Text(verbatim:hit.excerpt).lineLimit(2).foregroundStyle(.secondary).font(.callout)
                        }.padding(.vertical,5).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
            }
        }.task(id:key) {
            let snapshot = key
            busy = true
            associating = false
            notice = ""
            do { try await Task.sleep(nanoseconds:230_000_000) } catch { return }
            let readers = manager.slots.indices.compactMap { i in manager.reader(i).map{(i,$0)} }
            let word = term
            let task = Task.detached(priority:.userInitiated) { try Self.find(word,readers) }
            let result = await withTaskCancellationHandler(operation:{ await task.result },onCancel:{task.cancel()})
            guard !Task.isCancelled,key == snapshot else { return }
            if case .success(let pair) = result {
                hits = pair.0
                incomplete = pair.1
                if hits.isEmpty,word.count >= 2,!readers.isEmpty {
                    associating = true
                    if TitleEngine.available,let script = Bundle.main.url(forResource:"title_model",withExtension:"py") {
                        let fallback = Task.detached(priority:.userInitiated) { () throws -> ([HistoryHit],Bool) in
                            let terms = try TitleEngine(script:script).related(word,names:pair.2)
                            try Task.checkCancellation()
                            guard !terms.isEmpty else { return ([],false) }
                            let matches = try Self.find(word,readers,alternatives:terms)
                            return (matches.0,matches.1)
                        }
                        let extra = await withTaskCancellationHandler(operation:{ await fallback.result },onCancel:{fallback.cancel()})
                        guard !Task.isCancelled,key == snapshot else { return }
                        if case .success(let found) = extra {
                            hits = found.0
                            incomplete = incomplete || found.1
                            notice = hits.isEmpty ? "本机联想也未找到相关记录" : "未直接命中，以下为本机模型联想结果"
                        } else { notice = "本机联想暂不可用" }
                    } else { notice = "本机模型不可用" }
                }
            }
            else { hits = []; incomplete = true }
            completed = snapshot
            busy = false
        }
    }
}
