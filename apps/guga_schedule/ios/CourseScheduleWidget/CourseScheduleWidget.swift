import SwiftUI
import WidgetKit

struct DayEntry: TimelineEntry {
    let date: Date
    let name: String
    let rows: [String]
}
struct Provider: TimelineProvider {
    func placeholder(in context:Context)->DayEntry { DayEntry(date:Date(),name:"咕嘎课程表",rows:["08:00  课程"]) }
    func entry(_ date:Date, _ data:WidgetSnapshot?) -> DayEntry {
        let fmt=DateFormatter()
        fmt.locale=Locale(identifier:"en_US_POSIX")
        fmt.timeZone=TimeZone(identifier:"Asia/Shanghai")
        fmt.dateFormat="yyyy-MM-dd"
        return DayEntry(date:date,name:data?.name ?? "咕嘎课程表",rows:data?.days[fmt.string(from:date)] ?? [])
    }
    func getSnapshot(in context:Context,completion:@escaping(DayEntry)->Void){completion(entry(Date(),WidgetSnapshot.read()))}
    func getTimeline(in context:Context,completion:@escaping(Timeline<DayEntry>)->Void){
        let now=Date(), data=WidgetSnapshot.read()
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        let midnight=cal.startOfDay(for:now)
        let entries=[entry(now,data)] + (1...7).compactMap { cal.date(byAdding:.day,value:$0,to:midnight) }.map { entry($0,data) }
        completion(Timeline(entries:entries,policy:.atEnd))
    }
}
struct DayView:View {
    let entry:DayEntry
    var body:some View {
        let list=VStack(alignment:.leading,spacing:6) {
            Text(entry.name).font(.headline).lineLimit(1)
            if entry.rows.isEmpty {Text("今天没有课程").font(.subheadline)}
            ForEach(Array(entry.rows.prefix(5).enumerated()),id:\.offset) { row in Text(row.element).font(.caption).lineLimit(1) }
            Spacer(minLength:0)
        }.frame(maxWidth:.infinity,alignment:.leading).widgetURL(URL(string:"gugaschedule://timetable"))
        if #available(iOSApplicationExtension 17.0,*) { list.containerBackground(.background,for:.widget) }
        else {list.padding()}
    }
}
@main
struct CourseScheduleWidget:Widget {
    var body:some WidgetConfiguration {
        StaticConfiguration(kind:"GugaCourseWidget", provider:Provider()) { DayView(entry:$0) }
            .configurationDisplayName("今日课表").description("查看今天的课程、上课时间和地点。")
            .supportedFamilies([.systemSmall,.systemMedium,.systemLarge])
    }
}
