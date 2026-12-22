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
        let messages = try store.reader.page(row).0
        try Task.checkCancellation()
        let name = try propose(row,messages:messages,review:false)
        guard !name.isEmpty else { throw MeterError.offline }
        let record = TitleRecord(updated:row.updated,suggestion:name,original:old?.original,written:old?.written)
        try store.save(record,row)
        return record
    }

    func propose(_ row:LocalConversation,messages:[LocalMessage],review:Bool) throws -> String {
        let turns = messages.filter(\.fromUser).suffix(10).map {
            String(($0.text.components(separatedBy:"# My request:").last ?? "").prefix(800))
        }
        var name = ""
        if !turns.isEmpty {
            if process.processIdentifier == 0 { try start() }
            guard process.isRunning else { throw MeterError.offline }
            let reply = messages.last(where:{ !$0.fromUser })?.text ?? ""
            var data = try JSONSerialization.data(withJSONObject:["review":review,"title":row.title,"turns":turns,"reply":String(reply.prefix(300))])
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
            name = try JSONDecoder().decode(String.self,from:response)
        }
        try Task.checkCancellation()
        return name
    }
}
