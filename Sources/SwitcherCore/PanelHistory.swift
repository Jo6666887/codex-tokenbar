import Foundation
import SQLite3
import CryptoKit

private func object(_ data:Data) throws -> [String:Any] {
    guard let value = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw MeterError.offline }
    return value
}

private func query(_ url:URL,_ sql:String,_ args:[String] = []) throws -> [[String]] {
    var db:OpaquePointer?, statement:OpaquePointer?
    defer { sqlite3_finalize(statement); sqlite3_close(db) }
    let path = url.path
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
    if sqlite3_open_v2(path,&db,flags,nil) != SQLITE_OK { throw MeterError.offline }
    sqlite3_busy_timeout(db,1500)
    if sqlite3_prepare_v2(db,sql,-1,&statement,nil) != SQLITE_OK {
        // A closed WAL database may lack both sidecars. Only use immutable on a clean snapshot.
        guard !FileManager.default.fileExists(atPath:path+"-wal"),
              !FileManager.default.fileExists(atPath:path+"-shm") else { throw MeterError.offline }
        sqlite3_finalize(statement); statement = nil
        sqlite3_close(db); db = nil
        guard sqlite3_open_v2(url.absoluteString+"?immutable=1",&db,flags,nil) == SQLITE_OK,
              sqlite3_prepare_v2(db,sql,-1,&statement,nil) == SQLITE_OK else { throw MeterError.offline }
    }
    for (index,arg) in args.enumerated() {
        guard sqlite3_bind_text(statement,Int32(index+1),arg,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK else { throw MeterError.offline }
    }
    var rows = [[String]]()
    while true {
        try Task.checkCancellation()
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return rows }
        guard status == SQLITE_ROW else { throw MeterError.offline }
        rows.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement,$0).map { String(cString:$0) } ?? "" })
    }
}

extension LocalConversations {
    private func principal() throws -> [String] {
        let auth = try object(Data(contentsOf:home.appendingPathComponent("auth.json")))
        guard let tokens = auth["tokens"] as? [String:Any],let token = tokens["id_token"] as? String,
              let account = tokens["account_id"] as? String,!account.isEmpty else { throw MeterError.signedOut }
        let parts = token.components(separatedBy:".")
        guard parts.count == 3 else { throw MeterError.signedOut }
        var b = parts[1].replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        while b.count % 4 != 0 { b += "=" }
        guard let data = Data(base64Encoded:b),let claims = try? object(data),
              let email = claims["email"] as? String,
              SHA256.hash(data:Data(email.lowercased().utf8)).prefix(16).map({String(format:"%02x",$0)}).joined() == identity,
              let info = claims["https://api.openai.com/auth"] as? [String:Any],
              info["chatgpt_account_id"] as? String == account,
              let user = info["chatgpt_user_id"] as? String,!user.isEmpty else { throw MeterError.signedOut }
        return [account,user]
    }

    private func indexed(_ root:URL,_ archived:Bool,_ principal:[String],id:String? = nil) throws -> [LocalConversation] {
        let sql = """
        SELECT t.id,t.name,substr(t.preview,1,500),t.cwd,t.updated_at,t.thread_source,t.is_pinned,s.name,t.section_position,substr(t.title,1,200)
        FROM threads t LEFT JOIN thread_sections s ON s.id=t.thread_section_id
        WHERE t.creator_account_id=? AND t.creator_user_id=? AND t.archived=?
        AND t.source IN ('vscode','cli','appServer') AND t.attached_thread_parent_id IS NULL
        """
        let records = try query(root.appendingPathComponent("state_5.sqlite"),sql+(id == nil ? "" : " AND t.id=?"),principal+[archived ? "1":"0"]+(id.map{[$0]} ?? []))
        var pins = [String]()
        if id == nil {
            let settings = root.appendingPathComponent(".codex-global-state.sqlite")
            for row in (try? query(settings,"SELECT value FROM settings WHERE key='app-server-pinned-thread-order-v1'")) ?? [] {
                pins += (try? JSONDecoder().decode([String].self,from:Data(row[0].utf8))) ?? []
            }
            if let data = try? Data(contentsOf:root.appendingPathComponent(".codex-global-state.json")),
               let old = try? object(data)["pinned-thread-ids"] as? [String] { pins += old }
        }
        return records.compactMap { r in
            guard UUID(uuidString:r[0]) != nil else { return nil }
            let preview = r[2].components(separatedBy:"# My request:").last?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            let title = [r[1],preview,r[9],"无标题对话"].first{ !$0.isEmpty }!
            var row = LocalConversation(id:r[0],title:String(title.prefix(160)),project:URL(fileURLWithPath:r[3]).lastPathComponent,updated:Date(timeIntervalSince1970:Double(r[4]) ?? 0),automation:r[5]=="automation",owner:identity,home:home,archived:archived)
            row.origin = root
            row.pin = pins.firstIndex(of:r[0]) ?? ((r[6]=="1" || r[7]=="Pinned") ? (Int(r[8]) ?? Int.max-1) : nil)
            return row
        }
    }

    public func panelRows(archived:Bool) throws -> [LocalConversation] {
        let who = try principal()
        let base = FileManager.default.homeDirectoryForCurrentUser
        let meter = base.appendingPathComponent("Library/Application Support/CodexMeter")
        var seen = Set<String>(), roots = Set<String>(), result = [LocalConversation]()
        for root in [home,base.appendingPathComponent(".codex"),meter.appendingPathComponent("default"),meter.appendingPathComponent("C"),meter.appendingPathComponent("B"),meter.appendingPathComponent("A")] {
            guard roots.insert(root.standardizedFileURL.path).inserted,FileManager.default.fileExists(atPath:root.appendingPathComponent("state_5.sqlite").path) else { continue }
            result += try indexed(root,archived,who).filter { seen.insert($0.id).inserted }
        }
        guard try principal() == who else { throw MeterError.signedOut }
        return result.sorted { ($0.pin ?? Int.max) == ($1.pin ?? Int.max) ? $0.updated > $1.updated : ($0.pin ?? Int.max) < ($1.pin ?? Int.max) }
    }

    func checked(_ row:LocalConversation) throws -> LocalConversation? {
        guard row.owner == identity,row.home == home,let root = row.origin else { throw MeterError.signedOut }
        return try indexed(root,row.archived,principal(),id:row.id).first
    }

    func localPage(_ row:LocalConversation,_ cursor:String?) throws -> ([LocalMessage],String?) {
        guard try checked(row) != nil,let root = row.origin else { throw MeterError.signedOut }
        let sql = """
        SELECT rollout_ordinal,item_json FROM thread_items WHERE thread_id=? AND rollout_ordinal<CAST(? AS INTEGER)
        AND item_type IN ('userMessage','agentMessage') AND coalesce(json_extract(item_json,'$.phase'),'')!='commentary'
        ORDER BY rollout_ordinal DESC LIMIT 25
        """
        let records = try query(root.appendingPathComponent("thread_history_1.sqlite"),sql,[row.id,cursor ?? String(Int64.max)])
        let items = try records.prefix(24).reversed().map { try object(Data($0[1].utf8)) }
        return (Self.messages(in:[["items":items]]),records.count>24 ? records[23][0]:nil)
    }
}

extension LocalConversations {
    public func searchText(_ row:LocalConversation) throws -> [String] {
        guard let root = row.origin,try checked(row) != nil else { throw MeterError.signedOut }
        let sql = """
        SELECT item_json FROM thread_items WHERE thread_id=? AND item_type IN ('userMessage','agentMessage')
        AND coalesce(json_extract(item_json,'$.phase'),'')!='commentary' ORDER BY rollout_ordinal DESC
        """
        let records = try query(root.appendingPathComponent("thread_history_1.sqlite"),sql,[row.id])
        return try records.compactMap { record in
            let item = try object(Data(record[0].utf8))
            guard let message = Self.messages(in:[["items":[item]]]).first else { return nil }
            return message.fromUser ? message.text.components(separatedBy:"# My request:").last : message.text
        }
    }
}
