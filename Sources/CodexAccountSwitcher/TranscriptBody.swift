import SwiftUI

enum TranscriptBlock {
    case text(String, Int), code(String), table([[String]])
    static func parse(_ source:String) -> [Self] {
        let lines = source.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var result = [Self]()
        func cells(_ line:String) -> [String] {
            line.trimmingCharacters(in:.whitespaces).trimmingCharacters(in:CharacterSet(charactersIn:"|"))
                .components(separatedBy:"|").map { $0.trimmingCharacters(in:.whitespaces) }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in:.whitespaces)
            i += 1
            if line.isEmpty { continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                let fence = String(line.prefix(3))
                let start = i
                while i < lines.count && !lines[i].trimmingCharacters(in:.whitespaces).hasPrefix(fence) { i += 1 }
                result.append(.code(lines[start..<i].joined(separator:"\n")))
                i += 1
                continue
            }
            if line.contains("|"), i < lines.count, lines[i].contains("|") {
                let separator = cells(lines[i])
                if separator.count > 1 && separator.count == cells(line).count && separator.allSatisfy({ $0.range(of:"^:?-{2,}:?$",options:.regularExpression) != nil }) {
                    var rows = [cells(line)]
                    i += 1
                    while i < lines.count && lines[i].contains("|") && cells(lines[i]).count == separator.count {
                        rows.append(cells(lines[i]))
                        i += 1
                    }
                    result.append(.table(rows))
                    continue
                }
            }
            let n = line.prefix(while:{$0 == "#"}).count
            if (1...6).contains(n), line.dropFirst(n).first == " " {
                result.append(.text(String(line.dropFirst(n+1)),n))
            } else if ["- ","* ","+ "].contains(String(line.prefix(2))) {
                result.append(.text("•  " + line.dropFirst(2),0))
            } else if line.hasPrefix("> ") {
                result.append(.text(String(line.dropFirst(2)),-1))
            } else { result.append(.text(line,0)) }
        }
        return result
    }
}

struct TranscriptBody: View {
    let blocks:[TranscriptBlock]
    init(source:String) { blocks = TranscriptBlock.parse(source) }
    private func inline(_ raw:String) -> Text {
        var value = (try? AttributedString(markdown:raw,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(raw)
        for run in value.runs where run.link != nil {
            if !["https","http"].contains(run.link?.scheme?.lowercased() ?? "") { value[run.range].link = nil }
        }
        return Text(value)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            ForEach(blocks.indices,id:\.self) { i in
                switch blocks[i] {
                case let .text(s,n):
                    inline(s).font(n > 0 ? .system(size:n <= 2 ? 17 : 15,weight:.semibold) : .system(size:14))
                        .foregroundStyle(n < 0 ? Color.secondary : Color.primary)
                        .lineSpacing(5).fixedSize(horizontal:false,vertical:true)
                        .padding(.top,n > 0 ? 8 : 0)
                        .padding(.leading,n < 0 ? 12 : 0)
                        .overlay(alignment:.leading) { if n < 0 { Capsule().fill(.indigo).frame(width:3) } }
                case let .code(s):
                    ScrollView(.horizontal) { Text(verbatim:s).font(.system(size:12,design:.monospaced)).padding(12) }
                        .background(.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
                case let .table(rows):
                    let widths = rows[0].indices.map { c in
                        min(340, max(112, rows.map { ($0[c] as NSString).size(withAttributes:[.font:NSFont.boldSystemFont(ofSize:14)]).width + 30 }.max() ?? 112))
                    }
                    ScrollView(.horizontal) {
                        Grid(horizontalSpacing:0,verticalSpacing:0) {
                            ForEach(rows.indices,id:\.self) { r in
                                GridRow {
                                    ForEach(rows[r].indices,id:\.self) { c in
                                        inline(rows[r][c]).fontWeight(r == 0 ? .semibold : .regular)
                                            .monospacedDigit().padding(.horizontal,14).padding(.vertical,8)
                                            .frame(width:widths[c],alignment:c == 0 ? .leading : .trailing).fixedSize(horizontal:false,vertical:true)
                                    }
                                }.background(r == 0 ? Color.indigo.opacity(0.13) : Color.secondary.opacity(r % 2 == 0 ? 0.08 : 0.025))
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:8))
                    }
                }
            }
        }.textSelection(.enabled)
    }
}
