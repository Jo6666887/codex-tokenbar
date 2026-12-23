import Foundation

public struct LocalConversation: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let project: String
    public let updated: Date
    public let automation: Bool
    let owner: String
    let home: URL
    let archived: Bool
    public internal(set) var pin:Int? = nil
    var origin:URL? = nil
    public var historical:Bool { origin != nil && origin?.standardizedFileURL.path != home.standardizedFileURL.path }
}

public struct LocalMessage: Identifiable, Sendable {
    public let id: String
    public let fromUser: Bool
    public let text: String
}

public struct LocalConversations: Sendable {
    public let home:URL
    public let identity:String
    public init(home:URL,identity:String) {
        self.home = home
        self.identity = identity
    }

    private func listPage(archived:Bool, cursor:String? = nil, id:String? = nil) throws -> ([[String:Any]],String?) {
        var params:[String:Any] = [
            "currentAccountOnly":true, "archived":archived, "limit":100,
            "modelProviders":[String](), "sourceKinds":["vscode","cli","appServer"],
            "sortKey":"updated_at", "useStateDbOnly":true
        ]
        if let cursor { params["cursor"] = cursor }
        if let id { params["includedThreadIds"] = [id] }
        let reply = try CodexProbeService().historyRequest(home:home,identity:identity,method:"thread/list",parameters:params)
        guard let rows = reply["data"] as? [[String:Any]] else { throw MeterError.offline }
        return (rows, reply["nextCursor"] as? String)
    }

    public func list(archived: Bool) throws -> [LocalConversation] {
        var cursor:String?
        var result = [LocalConversation]()
        var ids = Set<String>()
        var cursors = Set<String>()
        repeat {
            try Task.checkCancellation()
            let (rows, next) = try listPage(archived:archived,cursor:cursor)
            for t in rows {
                guard let id = t["id"] as? String, UUID(uuidString:id) != nil, ids.insert(id).inserted else { continue }
                result.append(Self.parse(t,owner:identity,home:home,archived:archived))
            }
            cursor = next
        } while cursor.map({cursors.insert($0).inserted}) == true
        return result
    }

    private static func parse(_ t:[String:Any],owner:String,home:URL,archived:Bool) -> LocalConversation {
        let id = t["id"] as? String ?? ""
        let name = (t["name"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let preview = (t["preview"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let title = name.isEmpty ? String(preview.prefix(120)) : String(name.prefix(160))
        let project = (t["cwd"] as? String).map { URL(fileURLWithPath:$0).lastPathComponent } ?? ""
        let date = Date(timeIntervalSince1970:(t["updatedAt"] as? NSNumber)?.doubleValue ?? 0)
        return .init(id:id,title:title.isEmpty ? "无标题对话" : title,project:project,updated:date,
                    automation:t["threadSource"] as? String == "automation",owner:owner,home:home,archived:archived)
    }

    public static func messages(in turns:[[String:Any]]) -> [LocalMessage] {
        var messages = [LocalMessage]()
        for turn in turns {
            for item in turn["items"] as? [[String:Any]] ?? [] {
                guard let id = item["id"] as? String, let type = item["type"] as? String else { continue }
                var value:String
                switch type {
                case "userMessage":
                    let parts = item["content"] as? [[String:Any]] ?? []
                    value = parts.compactMap { piece -> String? in
                        guard let kind = piece["type"] as? String else { return nil }
                        if kind == "text" { return piece["text"] as? String }
                        return ["image","localImage","deferredImage"].contains(kind) ? "〔图片〕" : nil
                    }.joined(separator:"\n")
                case "agentMessage":
                    guard item["phase"] as? String != "commentary" else { continue }
                    value = item["text"] as? String ?? ""
                default: continue
                }
                guard !value.isEmpty else { continue }
                messages.append(.init(id:id,fromUser:type=="userMessage",text:value))
            }
        }
        return messages
    }

    public func visible(_ thread:LocalConversation) throws -> LocalConversation? {
        if thread.historical { return try checked(thread) }
        guard thread.owner == identity, thread.home == home,
              let item = try listPage(archived:thread.archived,id:thread.id).0.first(where:{$0["id"] as? String == thread.id})
        else { return nil }
        return Self.parse(item,owner:identity,home:home,archived:thread.archived)
    }

    public func rename(_ thread:LocalConversation,to name:String) throws {
        guard !thread.historical, !name.isEmpty, name.count <= 160,
              let current = try visible(thread), current.title == thread.title, current.updated == thread.updated
        else { throw MeterError.offline }
        try Task.checkCancellation()
        try CodexProbeService().setThreadName(home:home,identity:identity,id:thread.id,name:name)
        guard try visible(thread)?.title == name else { throw MeterError.offline }
    }

    public func page(_ thread:LocalConversation, cursor:String? = nil) throws -> ([LocalMessage],String?) {
        if thread.origin != nil { return try localPage(thread,cursor) }
        let page = try recent(thread,cursor:cursor)
        return (page.messages,page.cursor)
    }

    public func recent(_ thread:LocalConversation, cursor:String? = nil) throws -> (messages:[LocalMessage],cursor:String?,lastChat:Date?) {
        if thread.historical { let p = try localPage(thread,cursor); return (p.0,p.1,nil) }
        guard try visible(thread) != nil else { throw MeterError.signedOut }
        try Task.checkCancellation()
        var params:[String:Any] = ["threadId":thread.id,"limit":12,"itemsView":"summary","deferImages":true,"sortDirection":"desc"]
        if let cursor { params["cursor"] = cursor }
        let reply = try CodexProbeService().historyRequest(home:home,identity:identity,method:"thread/turns/list",parameters:params)
        guard let rows = reply["data"] as? [[String:Any]] else { throw MeterError.offline }
        return (Self.messages(in:rows.reversed()), reply["nextCursor"] as? String, TitleSchedule.lastChat(rows))
    }
}
