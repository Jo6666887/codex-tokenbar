import AppKit
import SwitcherCore

enum MenuRings {
    struct Gauge {
        var label:String
        var fraction:Double
        var color:NSColor
        var active:Bool
    }

    static func image(_ gauges:[Gauge],unread:Bool,extra:Int) -> NSImage {
        let size = NSSize(width:CGFloat(gauges.count*23 + (extra > 0 ? 22 : 0)),height:22)
        return NSImage(size:size,flipped:false) { _ in
            for (i,gauge) in gauges.enumerated() {
                let center = NSPoint(x:CGFloat(i*23)+11.5,y:11.5)
                let disk = NSBezierPath(ovalIn:NSRect(x:center.x-10,y:center.y-10,width:20,height:20))
                NSColor(white:0.08,alpha:0.78).setFill()
                disk.fill()
                NSColor.white.withAlphaComponent(0.32).setStroke()
                disk.lineWidth = 1
                disk.stroke()
                if gauge.fraction > 0 {
                    let path = NSBezierPath()
                    path.appendArc(withCenter:center,radius:9.35,startAngle:90,endAngle:90-360*gauge.fraction,clockwise:true)
                    path.lineWidth = 2.2
                    gauge.color.setStroke()
                    path.stroke()
                }
                drawText(gauge.label,at:center,size:gauge.label.count > 2 ? 8.3 : 10)
                if gauge.active {
                    NSColor.white.setFill()
                    NSBezierPath(roundedRect:NSRect(x:center.x-3,y:0,width:6,height:2),xRadius:1,yRadius:1).fill()
                }
            }
            if extra > 0 { drawText("+\(extra)",at:NSPoint(x:size.width-11,y:11),size:10) }
            if unread {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn:NSRect(x:size.width-5,y:17,width:5,height:5)).fill()
            }
            return true
        }
    }
    private static func drawText(_ text:String,at center:NSPoint,size:CGFloat) {
        let s = NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:size,weight:.bold),.foregroundColor:NSColor.white])
        s.draw(at:NSPoint(x:center.x-s.size().width/2,y:center.y-s.size().height/2))
    }
}
