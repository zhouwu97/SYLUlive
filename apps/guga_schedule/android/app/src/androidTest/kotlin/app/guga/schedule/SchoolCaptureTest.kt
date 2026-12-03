package app.guga.schedule

import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.json.JSONTokener
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Runs the bundled scripts in Android System WebView. All requests resolve to in-memory fixtures. */
@RunWith(AndroidJUnit4::class)
class SchoolCaptureTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val origin = "https://fixture.invalid"
    private fun asset(name:String) = inst.targetContext.assets.open("flutter_assets/assets/adapters/$name").bufferedReader().use { it.readText() }
    private fun evaluate(web:WebView, code:String):String {
        val done=CountDownLatch(1)
        var value=""
        inst.runOnMainSync { web.evaluateJavascript(code) { value=it ?: "null";done.countDown() } }
        assertTrue("WebView callback",done.await(8,TimeUnit.SECONDS))
        return value
    }

    private fun runFixture(adapter:String?, body:String="", response:String="return '';",
        problem:Boolean=false, pagePath:String="/jwglxt/kbcx/xskbcx_cxXskbcxIndex.html",
        source:String?=null, answers:MutableList<String>?=null, pageOrigin:String=origin,
        captureOptions:JSONObject=JSONObject(), afterStart:((WebView) -> Unit)?=null):JSONObject {
        lateinit var web: WebView
        val loaded=CountDownLatch(1)
        val fixture = """<meta charset="utf-8">$body<script>
          window.fetch = async (url,options) => {
              const data = await (async (url) => { $response })(String(url));
              if (data instanceof Response) return data;
              return typeof data === 'object' ? new Response(JSON.stringify(data)) : new Response(data);
          };
        </script>"""
        inst.runOnMainSync {
            web=WebView(inst.targetContext)
            web.settings.javaScriptEnabled=true
            web.settings.blockNetworkLoads=true
            web.webViewClient=object:WebViewClient(){override fun onPageFinished(view:WebView,url:String){loaded.countDown()}}
            web.loadDataWithBaseURL("$pageOrigin$pagePath",fixture,"text/html","UTF-8",null)
        }
        try {
            assertTrue(loaded.await(12,TimeUnit.SECONDS))
            val code=asset("bridge.js").replace("__TOKEN__","\"instance\"")
                .replace("__OPTIONS__", captureOptions.toString()).replace("__ORIGIN__",JSONObject.quote(pageOrigin)).replace("__ADAPTER__",source ?: asset(adapter!!))
            assertEquals("true",evaluate(web,code))
            afterStart?.invoke(web)
            repeat(60){
                val poll=evaluate(web,"JSON.stringify({q:__gugaCapture.question,r:__gugaCapture.result})")
                val data=JSONObject(JSONTokener(poll).nextValue().toString())
                if(!data.isNull("r")){
                    val r=data.getJSONObject("r")
                    if(problem) assertTrue(r.has("error")) else assertFalse(r.optString("error"),r.has("error"))
                    return r
                }
                if(!data.isNull("q")){
                    if (answers != null && answers.isEmpty()) {
                        throw AssertionError("$adapter 出现额外交互：${data.getJSONObject("q").getString("title")}")
                    }
                    val answer=answers?.removeAt(0) ?: when(data.getJSONObject("q").getString("kind")){"input"->"\"2026\"";"select"->"0";else->"true"}
                    evaluate(web,"__gugaCapture.answer($answer);true")
                }
                Thread.sleep(45)
            }
            throw AssertionError("adapter did not finish: $adapter")
        } finally {inst.runOnMainSync {web.destroy()}}
    }

    private fun check(result:JSONObject,rowsKey:String="day") {
        val course=result.getJSONArray("rows").getJSONObject(0)
        assertEquals("合成课程",course.getString("name"))
        assertEquals(1,course.getInt(rowsKey))
        assertTrue(course.getJSONArray("weeks").length()>0)
    }
    @Test fun zhengfang() {
        val doc="<select id='xnm'><option>2026</option></select><select id='xqm'><option>3</option></select>"
        for (prefix in listOf("/jwglxt", "")) {
            val response = """if (!url.startsWith('$origin$prefix/kbcx/')) return new Response('', {status:404});
                if (url.includes('XskbcxIndex')) throw Error('学期应直接从当前课表页读取');
                return url.includes('Xsgrkb') ? {kbList:[{kcmc:'合成课程',xqj:'1',jcs:'1-2',zcd:'1-5周(单)',xm:'测试',cdmc:'A101'}]} : [];"""
            val r = runFixture("wenhua_01.js", doc, response, pagePath="$prefix/kbcx/xskbcx_cxXskbcxIndex.html")
            check(r)
            assertEquals("2026-3", r.getString("term"))
            assertEquals("[1,3,5]", r.getJSONArray("rows").getJSONObject(0).getJSONArray("weeks").toString())
        }
    }

    private fun syluFixture(
        response: String = "",
        problem: Boolean = false,
        path: String = "/xtgl/index_initMenu.html",
        termIndex: Int = 1,
        page: String = "",
        afterStart: ((WebView) -> Unit)? = null,
    ): JSONObject = runFixture(
        "sylu.js",
        body = """$page<select id=xnm><option value=2025>2025</option></select>
            <select name=xqm><option value=12>第二学期</option></select>""",
        response = response,
        problem = problem,
        pageOrigin = "https://jxw.sylu.edu.cn",
        pagePath = path,
        answers = mutableListOf("\"2025\"", termIndex.toString()),
        captureOptions = JSONObject(
            """{"periods":[["08:00","08:45"],["08:55","09:40"],["10:00","10:45"],["10:55","11:40"],
                ["13:00","13:45"],["13:55","14:40"],["14:50","15:35"],["15:45","16:30"],
                ["16:40","17:25"],["17:35","18:20"],["19:30","20:15"],["20:25","21:10"]]}""",
        ),
        afterStart = afterStart,
    )

    @Test fun syluUndergraduateReadsTermWeeksAndEachRoom() {
        val result = syluFixture("""const path = new URL(url).pathname;
            const form = options.body;
            if (options.method !== 'POST' || form.get('xnm') !== '2025' || form.get('xqm') !== '12')
              throw Error('unexpected academic term');
            if (path === '/kbcx/xskbcxZccx_cxZcByXnxq.html')
              return [{zs:'2',rq:'2026-03-09/2026-03-15'},{zs:'1',rq:'2026-03-02/2026-03-08'}];
            if (path !== '/kbcx/xskbcx_cxXsKb.html' || form.get('kblx') !== '1')
              throw Error('unexpected timetable request');
            const course = {kcmc:'合成课程',xqj:'1',jc:'1-2节',xm:'测试教师',jxb_id:'A',kch_id:'C01'};
            return {kbList:[{...course,zcd:'1-5周(单),8周',cdmc:'A101'},
                {...course,zcd:'2-6（双）周',cdmc:'B202'},
                {...course,jc:'11—12',zcd:'10-12周',cdmc:'实验楼'}]};""",
            // 沈理正方页面把数组方法换成 (下标, 值) 顺序的实现，采集不能受影响。
            page = """<script>for (const k of ['some','map','filter','forEach','every','find']) {
                const native = Array.prototype[k];
                Array.prototype[k] = function(f, c) { return native.call(this, (v, i, a) => f.call(c, i, v, a)); };
            }</script>""") { web ->
            assertEquals("page year is selected", "\"2025\"", evaluate(web, "__gugaCapture.question.value"))
            evaluate(web, """__gugaCapture.answer('20');true""")
            assertEquals("named input validation", "\"请输入四位学年起始年份\"", evaluate(web, "__gugaCapture.question.error"))
        }
        check(result)
        assertEquals("2025-2026 第二学期", result.getString("term"))
        assertEquals("2026-03-02", result.getJSONObject("config").getString("semesterStartDate"))
        val rows = result.getJSONArray("rows")
        assertEquals(3, rows.length())
        assertEquals("[1,3,5,8]", rows.getJSONObject(0).getJSONArray("weeks").toString())
        assertEquals("[2,4,6]", rows.getJSONObject(1).getJSONArray("weeks").toString())
        assertEquals("测试教师", rows.getJSONObject(0).getString("teacher"))
        assertEquals("A101", rows.getJSONObject(0).getString("position"))
        assertEquals("B202", rows.getJSONObject(1).getString("position"))
        assertEquals("A", rows.getJSONObject(2).getString("teachingClassId"))
        assertEquals(2, rows.getJSONObject(0).getInt("endSection"))
        assertEquals(12, rows.getJSONObject(2).getInt("endSection"))
        assertEquals("19:30", result.getJSONArray("slots").getJSONObject(10).getString("startTime"))
    }

    @Test fun syluDistinguishesEmptyScheduleFromExpiredAndMalformedResponses() {
        val empty = syluFixture("""if (url.includes('Zccx')) return '<!doctype html>';
            if (options.body.get('xqm') !== '16') throw Error('short term was not selected');
            return {kbList:[]};""", termIndex=2)
        assertEquals(0, empty.getJSONArray("rows").length())
        assertTrue(empty.getJSONObject("config").getBoolean("confirmSemesterStart"))
        assertTrue(empty.getString("term").contains("短学期"))
        val expired = syluFixture("""return '<form action="/xtgl/login_slogin.html">用户登录</form>';""", problem=true)
        assertTrue(expired.getString("error").contains("重新登录"))
        val loginPage = syluFixture(problem=true, path="/xtgl/login_slogin.html")
        assertEquals(expired.getString("error"), loginPage.getString("error"))
        val bad = syluFixture("""return {items:[]};""", problem=true)
        assertTrue(bad.getString("error").contains("未返回课表列表"))
        val allRowsInvalid = syluFixture("""if (url.includes('Zccx')) return [];
            return {kbList:[{kcmc:'合成课程',xqj:'1',jc:'1-2',zcd:'未排定'}]};""", problem=true)
        assertTrue(allRowsInvalid.getString("error").contains("原课表已保留"))
    }
    @Test fun qiangzhi() {
        val table="<table id=timetable><tr><th>星期</th></tr><tr><td><div class=kbcontent style='display:none'>合成课程<br><font title='教师'>测试</font><font title='周次(节次)'>1-5周[1-2节]</font><font title='教室'>A101</font></div></td>"+"<td></td>".repeat(6)+"</tr></table>"
        val hengyang = "https://hysfjw.hynu.edu.cn"
        for ((host, path, prefix) in listOf(
            Triple(hengyang, "/jsxsd/", ""),
            Triple(origin, "/jw/jsxsd/", "/jw"),
            Triple(hengyang, "/", ""),
            Triple(hengyang, "/portal/index.html", ""),
        )) {
            val r = runFixture("hynu_01.js", pageOrigin=host, pagePath=path,
                response="""if (url !== '$host$prefix/jsxsd/xskb/xskb_list.do') throw Error('课表接口地址不匹配');
                    return ${JSONObject.quote(table)};""")
            check(r)
            assertTrue(r.getJSONArray("slots").length() > 0)
        }
    }
    @Test fun shuwei() {
        val init="""bg.form.addInput(form,"ids","101"); <input name="semester.id" value="24">"""
        val result="""unitCount=14; activity = new TaskActivity("A","合成课程(01)","1","A101","01101"); index = 0 * unitCount + 0;"""
        val r=runFixture("shnu.js",response="return url.includes('!courseTable') ? "+JSONObject.quote(result)+" : "+JSONObject.quote(init)+";")
        check(r);assertEquals("24",r.getString("term"))
    }
    @Test fun urp() {
        val r=runFixture("imu_01.js",response="""return {dateList:[{selectCourseList:[{courseName:'合成课程',attendClassTeacher:'测试',timeAndPlaceList:[{classDay:1,classSessions:'1',continuingSession:'2',classWeek:'10101',classroomName:'A101'}]}]}],jcsjbs:[{jc:'1',kssj:'0800',jssj:'0845'}]};""")
        check(r);assertEquals("08:00",r.getJSONArray("slots").getJSONObject(0).getString("startTime"))
        assertEquals(2, r.getJSONArray("rows").getJSONObject(0).getInt("endSection"))
        assertEquals("2026-2027-1-2", r.getString("term"))
    }
    @Test fun qingguo() {
        val table="<table id=manualArrangeCourseTable><tr><td id=TD0_1 rowspan=2>合成课程(1) (测试) (1-5,A101)</td></tr></table>"
        val r=runFixture("masu.js",body=table)
        check(r);assertEquals(11,r.getJSONArray("slots").length())
    }
    @Test fun haitQingguoUsesContextPathAndCalendarStart() {
        // 青果课表为 GBK；夹具响应是 UTF-8，这里让页面的 GBK 解码按 UTF-8 读回。
        val utf8 = "<script>const T=TextDecoder;window.TextDecoder=class{decode(b){return new T('utf-8').decode(b)}}</script>"
        val table = "<table><tr><td class=td><div style='padding-bottom:5px;'>合成课程<br>测试<br>1-5单[1-2]<br>A101</div></td></tr></table>"
        for (prefix in listOf("hngxyjw", "suzxyjw")) {
            val response = """if (!url.startsWith('$origin/$prefix/')) return new Response('', {status:404});
            if (url.includes('getDropLists')) return [{code:'2026-0',name:'2026-2027学年秋季学期'}];
            if (url.includes('wdkb')) return "<input type=hidden id='xh' value='X1'>";
            if (url.includes('xskcb10319')) return ${JSONObject.quote(table)};
            return '<th>星期一<br>08-31</th>';"""
            val r = runFixture("hait.js", utf8, response, pagePath="/$prefix/MainFrm.html",
                answers=mutableListOf("true", "0", "__gugaCapture.question.value"))
            check(r)
            assertEquals("[1,3,5]", r.getJSONArray("rows").getJSONObject(0).getJSONArray("weeks").toString())
            assertEquals("2026-08-31", r.getJSONObject("config").getString("semesterStartDate"))
            assertEquals("2026-2027学年秋季学期", r.getString("term"))
        }
    }

    @Test fun missingCoursePathShowsLoginUrlHint() {
        data class Fixture(val script: String, val path: String, val response: String, val answers: List<String>)
        val notFound = "return new Response('', {status:404});"
        val fixtures = listOf(
            Fixture("wenhua_01.js", "/login", notFound, emptyList()),
            Fixture("hynu_01.js", "/portal/index.html",
                """if (url !== '$origin/jsxsd/xskb/xskb_list.do') throw Error('课表接口地址不匹配');
                    $notFound""",
                listOf("true", "\"2026\"", "0")),
            Fixture("hait.js", "/", "throw Error('青果无上下文路径时不应请求');", emptyList()),
            Fixture("zmu.js", "/",
                """if (url === '/new/student/xsgrkb/week.page')
                      return '<select id=xnxqdm><option value=202601>2026-2027-1</option></select>';
                    if (url !== '/new/student/xsgrkb/getCalendarWeekDatas') throw Error('课表接口地址不匹配');
                    $notFound""",
                listOf("true", "0")),
        )
        for ((script, path, response, steps) in fixtures) {
            val answers = steps.toMutableList()
            val result = runFixture(script, response=response,
                pagePath=path, problem=true, answers=answers)
            assertTrue("$script 未走完正常采集交互", answers.isEmpty())
            assertEquals(script, "没找到课表接口，请确认填写的是教务系统登录页网址", result.getString("error"))
        }
    }
    @Test fun zmuChengfangReadsNewOrLegacyLine() {
        val hours = """[{"jcdm":"01","qssj":"08:00","jssj":"08:45"},{"jcdm":"02","qssj":"08:55","jssj":"09:40"}]"""
        val select = "<select id=xnxqdm><option value='202502'>2025-2026-2</option><option value='202601' selected>2026-2027-1</option></select>"
        val newLine = runFixture("zmu.js", response = """
            if (url.includes('week.page')) return ${JSONObject.quote("$select<script>var businessHours = \$.parseJSON('$hours');</script>")};
            return {code:0,data:[{kcmc:'合成课程',xq:'1',ps:'1',pe:'2',zc:'1,2',teaxms:'测试[讲师]',jxcdmc2:'A101-1,B202-2'},
                {kcmc:'合成课程',xq:'1',ps:'1',pe:'2',zc:'3',teaxms:'测试',jxcdmc:'A101',qssj:'2026-09-14 08:00:00'}]};""",
            answers = mutableListOf("true", "__gugaCapture.question.value"))
        check(newLine)
        assertEquals(2, newLine.getJSONArray("rows").length())
        assertEquals("[1,3]", newLine.getJSONArray("rows").getJSONObject(0).getJSONArray("weeks").toString())
        assertEquals("2026-2027-1", newLine.getString("term"))
        assertEquals("2026-08-31", newLine.getJSONObject("config").getString("semesterStartDate"))
        assertEquals("09:40", newLine.getJSONArray("slots").getJSONObject(1).getString("endTime"))

        val legacy = runFixture("zmu.js", response = """
            if (url.includes('week.page')) return '<form>请登录</form>';
            if (url.includes('getXsgrbkList')) return ${JSONObject.quote(select)};
            if (url.endsWith('zc=1')) return [[], [{xqmc:'2',rq:'2026-09-01'},{xqmc:'1',rq:'2026-08-31'}]];
            const row = {kcmc:'合成课程',xq:'1',jcdm2:'01,02',teaxms:'测试',jxcdmc:'A101'};
            return [[{...row,zc:'1'},{...row,zc:'3'},{...row,kcmc:'',zc:'2'}], []];""")
        check(legacy)
        assertEquals("[1,3]", legacy.getJSONArray("rows").getJSONObject(0).getJSONArray("weeks").toString())
        assertEquals(2, legacy.getJSONArray("rows").getJSONObject(0).getInt("endSection"))
        assertEquals("2026-08-31", legacy.getJSONObject("config").getString("semesterStartDate"))
        assertEquals(0, legacy.getJSONArray("slots").length())
        runFixture("zmu.js", response = "return '<form>请登录</form>';", problem = true)
    }
    @Test fun nanNa() {
        val cells=listOf("1","C01","合成课程","","测试","","周一 1-2节 1-5周 A101","","","","").joinToString(""){"<td>$it</td>"}
        val r=runFixture("njubksjw2.js",body="<h2 id=dqxnxqkclb>测试学期</h2><table><tbody><tr>$cells</tr></tbody></table>")
        check(r,"week_time");assertEquals("测试学期",r.getString("term"))
    }
    @Test fun emptyAndExpiredSession() {
        val page="<select id='xnm'><option>2026</option></select><select id='xqm'><option>3</option></select>"
        assertEquals(0,runFixture("wenhua_01.js",page,"return {kbList:[]};").getJSONArray("rows").length())
        runFixture("wenhua_01.js",page,"return '<form>请登录</form>';",problem=true)
    }
    @Test fun sameOriginFrameAndChangedRows() {
        val page = "<table id=manualArrangeCourseTable><tr>" +
            "<td id=TD0_1>合成课程(01) (教师) (1-5,A101)</td><td id=TD11_1>未识别的排课</td></tr></table>"
        val result = runFixture("masu.js", body = "<iframe srcdoc=\"$page\"></iframe>")
        check(result)
        assertEquals("01", result.getJSONArray("rows").getJSONObject(0).getString("teachingClassId"))
        assertEquals(1, result.getJSONObject("config").getInt("skippedRows"))
        runFixture("njubksjw2.js", body = "<h2 id=dqxnxqkclb>学期</h2><table><tr><td>页面结构已变化</td></tr></table>", problem = true)
    }
    @Test fun separateClassesAndEmptyGrids() {
        val selects = "<select id=xnm><option>2026</option></select><select id=xqm><option>3</option></select>"
        val twoClasses = """const row={kcmc:'同名课',xqj:1,jcs:'1-2',zcd:'1-5周'};return url.includes('Xsgrkb') ? {kbList:[{...row,jxb_id:'A'},{...row,jxb_id:'B'}]} : [];"""
        assertEquals(2, runFixture("wenhua_01.js", selects, twoClasses).getJSONArray("rows").length())
        val emptyGrid = "<table id=timetable><tr><th>星期</th></tr><tr>" + "<td></td>".repeat(7) + "</tr></table>"
        assertEquals(0, runFixture("hynu_01.js", pagePath="/jsxsd/", response = "return "+JSONObject.quote(emptyGrid)+";").getJSONArray("rows").length())
        runFixture("hynu_01.js", pagePath="/jsxsd/", response = "return '<form>请登录</form>';", problem = true)
    }
    @Test fun hezeSeasonalTimetable() {
        val select = "<select id=xnxq01id><option value='2026-2027-1'>秋季</option></select>"
        val header = "一二三四五六日".map { "<th>周$it</th>" }.joinToString("")
        val table = "$select<table><tr>$header</tr><tr><td name=kbDataTd><ul class=courselists>" +
                "<li class=courselists-item><span class=qz-hasCourse-title>合成课程</span>" +
                "<span class=qz-hasCourse-abbrinfo>时间：1-3周[5-6节]；老师：测试；地点：A101</span></li></ul></td></tr></table>"
        val r = runFixture("sg-hzu--hzu.js", response="return " + JSONObject.quote(table) + ";", pagePath="/jsxsd/xskb/xskb_list.do")
        check(r)
        assertEquals("14:00", r.getJSONArray("slots").getJSONObject(4).getString("startTime"))
        val template = r.getJSONObject("combo").getJSONArray("publicSchedules").getJSONObject(0)
        assertEquals("2026-10-04", template.getString("endDate"))
        val slots = template.getJSONArray("timeSlots")
        assertEquals(10, slots.length())
        assertEquals("08:00", slots.getJSONObject(0).getString("startTime"))
        assertEquals("14:30", slots.getJSONObject(4).getString("startTime"))
    }

    @Test fun graduateSelectionSystemsDecodeNestedCourses() {
        val body = """<pre>{"results":[{"XNXQMC":"测试学期","KCMC":"合成课程","KCDM":"G11",
            "RKJS":"测试","PKSJDD":"1-3周 星期一[1-2节]A101"}]}</pre>"""
        for (adapter in listOf("nju-njuyjsxk.js", "nju-sjtuyjsxk.js")) {
            val r = runFixture(adapter, body=body)
            check(r, "week_time")
            assertEquals("测试学期", r.getString("term"))
            val row = r.getJSONArray("rows").getJSONObject(0)
            assertEquals(1, row.getInt("time_count"))
            assertEquals("[1,2,3]", row.getJSONArray("weeks").toString())
            runFixture(adapter, body="<main>请登录</main>", problem=true)
        }
    }

    @Test fun aliasValidationCancellationAndDraftOrder() {
        val contract = """
          const api = window.AndroidBridgePromise;
          window.checkYear = text => text === '2026' ? false : '请输入2026';
          if (await api.showAlert('提示', '是否继续？', '确认') !== false) throw Error('alert cancel');
          if (await api.showSingleSelection('学期', '["春季"]', 0) !== null) throw Error('selection cancel');
          const year = await api.showPrompt('学年', '填写', '', 'checkYear');
          if (year !== '2026') throw Error('prompt validation');
          if (await api.showPrompt('可选输入', '填写', '') !== null) throw Error('prompt cancel');
          let rejected = false;
          try { await api.saveComboSchedule('{"publicSchedules":[]}'); } catch (_) { rejected = true; }
          if (!rejected || AndroidBridge !== window.shiguangBridge) throw Error('alias or save order');
          await api.saveImportedCourses('[]');
          window.AndroidBridge.notifyTaskCompletion();
        """
        val result = runFixture(null, source=contract, answers=mutableListOf("null","null","\"bad\"","\"2026\"","null"))
        assertEquals(0, result.getJSONArray("rows").length())
    }

    @Test fun delayedSchoolResponseKeepsCaptureOpenUntilDraft() {
        val index = """bg.form.addInput(form,"ids","101"); <span id="semesterBar1Semester"></span>"""
        val semesters = """{semesters:{'2026-2027':[{id:17,schoolYear:'2026-2027',name:'秋季',},],},}"""
        val schedule = """activity = new TaskActivity("id","教师","课号","合成课程","位置","A101","01101"); index = 0 * unitCount + 0;"""
        val responses = """if (url.includes('dataQuery')) return ${JSONObject.quote(semesters)};
            if (url.includes('!courseTable')) return ${JSONObject.quote(schedule)};
            await new Promise(resolve => { window.releaseIndex = resolve; });
            return ${JSONObject.quote(index)};"""
        val result = runFixture("sg-cuit--cuit_bk_old.js", response=responses) { web ->
            assertEquals("true", evaluate(web, "typeof releaseIndex === 'function'"))
            assertEquals("capture finished while the index request was pending", "null", evaluate(web, "__gugaCapture.result"))
            evaluate(web, "releaseIndex();true")
        }
        check(result)
        assertEquals("2026-2027 秋季学期", result.getString("term"))
        assertEquals(12, result.getJSONArray("slots").length())
    }

    @Test fun semesterChoiceWaitsForResponseAndHonorsCancel() {
        val response = """await new Promise(resolve => { window.releaseList = resolve; });
            return "<select id='xnxq01id'><option value='2026-2027-1'>秋季</option></select>";"""
        val result = runFixture("sg-ynufe--ynufe.js", response=response, problem=true, answers=mutableListOf("null")) { web ->
            assertEquals("null", evaluate(web, "__gugaCapture.result"))
            evaluate(web, "releaseList();true")
        }
        assertEquals("已取消导入", result.getString("error"))
    }

    @Test fun waitingForSchoolLoginReportsItsOwnDeadline() {
        val result = runFixture("sg-fjpit--fjpit_01.js", problem=true, pageOrigin="https://jw.fjpit.com") { web ->
            assertEquals("true", evaluate(web, "__gugaCapture.waitingForLogin === true && __gugaCapture.result === null"))
            evaluate(web, "const now = Date.now(); Date.now = () => now + 301000;true")
        }
        assertTrue(result.getString("error").contains("未等到登录状态"))
    }

    @Test fun schoolLoginResumesCollectionOnTheSamePage() {
        val response = """const path = new URL(url).pathname.split('/').pop();
            const records = {
              semesters:{semesters:[{value:'2026-1',isCurrent:true}]},
              semesterConfig:{semestersConfig:{totalWeeks:2,startDate:'2026-09-01'}},
              scheduleTime:[{jcdm:1,jcmc:'第一节',jcskkssj:'08:00',jcskjssj:'08:45'}],
              schedule:{list:[{course:'合成课程',DayIndex:1,startNode:1,endNode:1}]}
            };
            return {code:1,data:records[path]};"""
        val result = runFixture("sg-fjpit--fjpit_01.js", body="<main id=app></main>", response=response,
            pageOrigin="https://jw.fjpit.com") { web ->
            assertEquals("true", evaluate(web, "__gugaCapture.waitingForLogin === true && __gugaCapture.result === null"))
            evaluate(web, """document.getElementById('app').__vue_app__ = {config:{globalProperties:{
                ${'$'}pinia:{_s:new Map([['access',{accessToken:'fixture'}]])}
            }}};true""")
        }
        check(result)
        assertEquals("[1,2]", result.getJSONArray("rows").getJSONObject(0).getJSONArray("weeks").toString())
        assertEquals("2026-08-31", result.getJSONObject("config").getString("semesterStartDate"))
        assertEquals("08:45", result.getJSONArray("slots").getJSONObject(0).getString("endTime"))
    }

    @Test fun everyDirectoryEntryStartsInSystemWebView() {
        val context = inst.targetContext
        val entries = org.json.JSONArray(context.assets.open("flutter_assets/assets/schools.json").bufferedReader().use { it.readText() })
        val results = java.io.File(context.filesDir, "adapter-smoke.tsv")
        val errors = mutableListOf<String>()
        val ids = mutableSetOf<String>()
        results.bufferedWriter().use { out ->
            out.appendLine("id\tscript\tresult\tcheckpoint")
            for (i in 0 until entries.length()) {
                val row = entries.getJSONObject(i)
                val id = row.getString("id")
                val file = row.getString("script")
                check(ids.add(id)) { "duplicate catalog ID $id" }
                val checkpoint = try { smoke(row) } catch (failure: Throwable) {
                    val detail = (failure.message ?: failure.javaClass.simpleName).replace(Regex("[\\r\\n\\t]"), " ").take(200)
                    errors.add("$id $detail")
                    "FAIL\t$detail"
                }
                out.appendLine("$id\t$file\t$checkpoint")
                out.flush()
            }
        }
        assertEquals(327, ids.size)
        assertTrue(errors.joinToString("\n"), errors.isEmpty())
    }

    private fun smoke(row: JSONObject): String {
        lateinit var web: WebView
        val loaded = CountDownLatch(1)
        val navigated = java.util.concurrent.atomic.AtomicReference<android.net.Uri>()
        val pageOrigin = row.getJSONArray("captureOrigins").getString(0)
        val pageUrl = row.optString("targetUrl").takeIf { it.startsWith("$pageOrigin/") } ?: "$pageOrigin/guga-fixture"
        val controls = if (row.optBoolean("prepareSelection"))
            "<button class=yxkc-window-btn>已选课</button><button class=jqx-tabs-titleContentWrapper>列表</button>" else ""
        val body = """<meta charset=utf-8><body><main>请登录学校教务</main>$controls<script>
            window.fixtureErrors=[];
            addEventListener('error', e => fixtureErrors.push(e.message || 'window.error'));
            addEventListener('unhandledrejection', e => fixtureErrors.push(String(e.reason)));
            window.fetch = async () => new Response('{"authenticated":false}', {status:401, headers:{'Content-Type':'application/json'}});
          </script></body>"""
        inst.runOnMainSync {
            web = WebView(inst.targetContext)
            if (androidx.webkit.WebViewFeature.isFeatureSupported(androidx.webkit.WebViewFeature.MULTI_PROFILE)) {
                androidx.webkit.WebViewCompat.setProfile(web, "guga-offline-adapter-tests")
            }
            web.settings.javaScriptEnabled = true
            web.settings.domStorageEnabled = true
            web.settings.blockNetworkLoads = true
            web.webViewClient = object: WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: android.webkit.WebResourceRequest): Boolean {
                    if (request.isForMainFrame) navigated.set(request.url)
                    return true
                }
                override fun onPageFinished(view: WebView, url: String) { loaded.countDown() }
            }
            web.loadDataWithBaseURL(pageUrl, body, "text/html", "UTF-8", null)
        }
        try {
            assertTrue("fixture load", loaded.await(12, TimeUnit.SECONDS))
            val code = asset("bridge.js")
                .replace("__ORIGIN__", JSONObject.quote(pageOrigin)).replace("__TOKEN__", "\"smoke\"")
                .replace("__OPTIONS__", row.toString()).replace("__ADAPTER__",  "document.documentElement.dataset.started = 'yes';" + asset(row.getString("script")))
            assertEquals("script parse and launch", "true", evaluate(web, code))
            val until = android.os.SystemClock.elapsedRealtime() + row.optLong("delayMs") + 26000
            while (android.os.SystemClock.elapsedRealtime() < until) {
                val raw = evaluate(web, """JSON.stringify({q:__gugaCapture.question?.kind, r:__gugaCapture.result, waiting:__gugaCapture.waitingForLogin,
                    entered:document.documentElement.dataset.started,uncaught:fixtureErrors})""")
                val state = JSONObject(JSONTokener(raw).nextValue().toString())
                assertEquals("uncaught error", "[]", state.getJSONArray("uncaught").toString())
                val result = state.optJSONObject("r")
                val step = when {
                    navigated.get() != null -> {
                        val target = navigated.get()
                        val origins = row.getJSONArray("origins")
                        assertTrue("unexpected navigation origin", (0 until origins.length()).any {
                            origins.getString(it) == "${target.scheme}://${target.encodedAuthority}"
                        })
                        "请求打开学校目标页"
                    }
                    state.optBoolean("waiting") && result == null -> "等待本人登录"
                    !state.isNull("q") -> "提示交互 " + state.getString("q")
                    result == null -> null
                    !result.has("error") -> "返回草稿"
                    result.getString("type") == "NetworkError" -> "离线教务请求失败"
                    result.getString("type") == "Error" -> {
                        val detail = result.getString("error")
                        val defect = Regex("SyntaxError|ReferenceError|TypeError|not (a function|defined)|Cannot (read|set)|Unexpected token|桥接(接口)?(缺失|不完整)|未检测到.*桥接", RegexOption.IGNORE_CASE)
                        assertFalse(detail, defect.containsMatchIn(detail))
                        assertFalse("progress reported as final error: $detail", detail.startsWith("正在"))
                        "未登录或未进入课表 · " + detail.replace(Regex("[\\r\\n\\t]"), " ").take(100)
                    }
                    else -> throw AssertionError(result.getString("type") + " " + result.getString("error"))
                }
                if (step != null) {
                    assertEquals("adapter body entered","yes",state.optString("entered"))
                    Thread.sleep(60)
                    assertEquals("late rejection", "\"[]\"", evaluate(web,"JSON.stringify(fixtureErrors)"))
                    return "PASS\t$step"
                }
                Thread.sleep(45)
            }
            throw AssertionError("启动后未到达交互或结果")
        } finally { inst.runOnMainSync { web.stopLoading(); web.destroy() } }
    }
}
