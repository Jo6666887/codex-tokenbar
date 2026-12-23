import Foundation
import SwitcherCore

struct TitleRecord: Codable, Sendable {
    let updated: Date
    var suggestion: String
    var original: String?
    var written: String?
}

struct TitleStore: Sendable {
    let reader: LocalConversations
    static let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("CodexMeter/LocalTitles")
    private func path(_ row:LocalConversation) -> URL {
        Self.root.appendingPathComponent("cache/\(reader.identity)/\(row.id).json")
    }
    func load(_ row:LocalConversation) -> TitleRecord? {
        guard let data = try? Data(contentsOf:path(row)) else { return nil }
        return try? JSONDecoder().decode(TitleRecord.self,from:data)
    }
    func save(_ record:TitleRecord,_ row:LocalConversation) throws {
        let dest = path(row)
        try FileManager.default.createDirectory(at:dest.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(record).write(to:dest,options:.atomic)
    }
    func sync(_ row:LocalConversation, name:String) throws {
        guard var record = load(row), !name.isEmpty, name != row.title else { throw MeterError.offline }
        if record.written != row.title { record.original = row.title }
        if record.original == name { record.suggestion = name }
        record.written = name
        try save(record,row)
        try reader.rename(row,to:name)
        if let fresh = try reader.visible(row) {
            let result = TitleRecord(updated:fresh.updated,suggestion:record.suggestion,original:record.original,written:name)
            try save(result,row)
        }
    }
}

final class TitleEngine {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private let script:URL
    init(script:URL) {
        self.script = script
    }
    static var available:Bool {
        let root = TitleStore.root
        return FileManager.default.isExecutableFile(atPath:root.appendingPathComponent("venv/bin/python").path)
            && FileManager.default.fileExists(atPath:root.appendingPathComponent("model/tokenizer_config.json").path)
    }
    private func start() throws {
        let root = TitleStore.root
        process.executableURL = root.appendingPathComponent("venv/bin/python")
        process.arguments = ["-I",script.path,root.appendingPathComponent("model").path]
        process.environment = ["HOME":NSHomeDirectory(),"PATH":"/usr/bin:/bin","HF_HUB_OFFLINE":"1","HF_HUB_DISABLE_TELEMETRY":"1","TOKENIZERS_PARALLELISM":"false","PYTHONIOENCODING":"utf-8","LANG":"en_US.UTF-8"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .utility
        try process.run()
    }
    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
    func generate(_ row:LocalConversation,store:TitleStore) throws -> TitleRecord {
        let old = store.load(row)
        let page = try store.reader.recent(row)
        try Task.checkCancellation()
        let name = try propose(row,reader:store.reader,page:page,review:false)
        guard !name.isEmpty else { return old ?? TitleRecord(updated:row.updated,suggestion:"") }
        let record = TitleRecord(updated:row.updated,suggestion:name,original:old?.original,written:old?.written)
        try store.save(record,row)
        return record
    }

    func propose(_ row:LocalConversation,reader:LocalConversations,page:(messages:[LocalMessage],cursor:String?,lastChat:Date?),review:Bool) throws -> String {
        var current = page
        var seen = Set<String>()
        var turns = [String]()
        while true {
            let requests = current.messages.filter(\.fromUser).map {
                String(($0.text.components(separatedBy:"# My request:").last ?? "").prefix(800))
            }
            turns.insert(contentsOf:requests,at:0)
            guard let cursor = current.cursor else { break }
            guard seen.count < 40, seen.insert(cursor).inserted else { return "" }
            try Task.checkCancellation()
            current = try reader.recent(row,cursor:cursor)
        }
        var name = ""
        if !turns.isEmpty {
            name = try ask(["review":review,"title":row.title,"turns":turns])
        }
        try Task.checkCancellation()
        return name
    }

    private func ask(_ request:[String:Any]) throws -> String {
            if process.processIdentifier == 0 { try start() }
            guard process.isRunning else { throw MeterError.offline }
            var data = try JSONSerialization.data(withJSONObject:request)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf:data)
            let handle = output.fileHandleForReading
            var response = Data()
            while response.last != 10 {
                try Task.checkCancellation()
                var fd = pollfd(fd:handle.fileDescriptor,events:Int16(POLLIN),revents:0)
                guard poll(&fd,1,90000) > 0 else { throw MeterError.offline }
                let chunk = handle.availableData
                guard !chunk.isEmpty, response.count < 4096 else { throw MeterError.offline }
                response.append(chunk)
            }
            return try JSONDecoder().decode(String.self,from:response)
    }

    func related(_ term:String,names:[String]) throws -> [String] {
        try Task.checkCancellation()
        let reply = try ask(["search":String(term.prefix(96)),"names":names])
        return reply.split(separator:"|").map(String.init)
    }

    func pending(_ row:LocalConversation,reader:LocalConversations) throws -> Bool {
        let cache = "pending.v2."+reader.identity+"."+row.id
        let stamp = String(row.updated.timeIntervalSince1970)
        if let value = UserDefaults.standard.string(forKey:cache),value.hasPrefix(stamp+"/") {
            return value.hasSuffix("/yes")
        }
        let messages = try reader.page(row).0
        guard let last = messages.last,!last.fromUser else { return false }
        let decision = try ask(["reply":String(last.text.suffix(1200))])
        guard decision != "未知" else { return false }
        let flag = decision == "待处理"
        UserDefaults.standard.set(stamp+(flag ? "/yes":"/no"),forKey:cache)
        return flag
    }
}
