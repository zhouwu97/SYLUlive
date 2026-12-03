// 咕嘎本地适配：将采集入口的异步结果交给预览草稿。
function scheduleHtmlParser() {
  let WEEK_WITH_BIAS = ["", "一", "二", "三", "四", "五", "六", "日"];
  let WEEK_NUM = 18;

  let data;
  try { data = JSON.parse(document.body.innerText); }
  catch (_) { throw Error("请先进入已选课程结果页"); }
  if (!Array.isArray(data?.results) || !data.results.length)
    throw Error("当前页面缺少已选学期与课程，无法确认空表");
  let name = data["results"][data["results"].length - 1]["XNXQMC"];
  let rst = { name: name, courses: [] };
  data["results"].forEach((e) => {
    // console.log(e['XNXQMC']);
    let sem = e["XNXQMC"];
    if (sem != name) return;

    let course_name = e["KCMC"];
    let class_number = e["KCDM"];
    let teacher = e["RKJS"];
    let test_time = "";
    let test_location = "";
    let course_info = e["XKBZ"];
    let info_str = e["PKSJDD"];
    // 自由时间课程处理
    if (info_str == null) info_str = "";
    let info_list = info_str.split(";");
    info_list.forEach((i) => {
      let week_time = 0;
      let start_time = 0;
      let time_count = 0;
      let classroom = "";
      let weeks = [];
      //pattern: xx(-xx)(单/双)周 星期x[x-x节]x
      let pattern = new RegExp(
        "(\\d{1,2})(-(\\d{1,2}))?(单|双)?周 星期(.)\\[(\\d{1,2})(-(\\d{1,2}))?节](.*)",
        "i",
      );
      let strs = pattern.exec(i);
      if (strs != null) {
        for (let z = 0; z < WEEK_WITH_BIAS.length; z++) {
          if (WEEK_WITH_BIAS[z] == strs[5]) week_time = z;
        }
        if (strs[4] == "单") {
          for (let z = parseInt(strs[1]); z <= parseInt(strs[3]); z += 2)
            weeks.push(z);
        } else if (strs[4] == "双") {
          for (let z = parseInt(strs[1]); z <= parseInt(strs[3]); z += 2)
            weeks.push(z);
        } else if (typeof strs[2] == "undefined") {
          // Just a single weak ...
          weeks.push(parseInt(strs[1]));
        } else {
          for (let z = parseInt(strs[1]); z <= parseInt(strs[3]); z++)
            weeks.push(z);
        }
        start_time = parseInt(strs[6]);
        if (typeof strs[8] != "undefined") {
          time_count = parseInt(strs[8]) - parseInt(strs[6]);
        } else {
          time_count = 0;
        }
        classroom = strs[9];
      } else {
        // 自由时间周数填充
        for (let z = 1; z <= WEEK_NUM; z++) weeks.push(z);
      }
      rst["courses"].push({
        name: course_name,
        classroom: classroom,
        class_number: class_number,
        teacher: teacher,
        test_time: test_time,
        test_location: test_location,
        link: null,
        weeks: weeks,
        week_time: week_time,
        start_time: start_time,
        time_count: time_count,
        import_type: 1,
        info: course_info,
        data: null,
      });
    });
  });
  rst["courses"] = JSON.stringify(rst["courses"]);
  return encodeURIComponent(JSON.stringify(rst));
}
return scheduleHtmlParser();
