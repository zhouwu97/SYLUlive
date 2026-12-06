import '../config/app_contacts.dart';

class LegalDocument {
  final String id;
  final String title;
  final String summary;
  final String body;
  final bool requiredForRegistration;
  final bool eduOnly;

  const LegalDocument({
    required this.id,
    required this.title,
    required this.summary,
    required this.body,
    this.requiredForRegistration = true,
    this.eduOnly = false,
  });
}

/// 法律文档版本必须和服务端 models.LegalDocumentVersion 同步更新。
class LegalDocuments {
  static const version = '2026-12-05-r1';

  static const userAgreement = LegalDocument(
    id: 'user_agreement',
    title: '用户协议',
    summary: '账号、服务范围、行为规范与账号注销规则',
    body: '''
版本：2026-11-11

一、服务说明
本服务提供校园信息、社区互动、课程与其他校园工具。请在合法、善意且不侵害他人权益的前提下使用。

二、账号与内容
请妥善保管账号。不得冒用他人身份、发布违法或侵权内容、实施欺诈、骚扰、恶意营销或绕过安全机制。你应对自行发布的内容负责。

三、分项授权与账号注销
教务绑定、远程消息推送和本地提醒分别管理，可在对应功能入口关闭或撤回。你也可以使用密码确认注销账号，注销后身份资料会被清除或匿名化。

四、联系我们
${AppContacts.legalContactText}

个人信息与账号相关请求可在“隐私与数据权利”中提交并查看处理状态。
''',
  );

  static const privacyPolicy = LegalDocument(
    id: 'privacy_policy',
    title: '隐私政策',
    summary: '个人信息处理目的、范围、保存与权利行使方式',
    body: '''
版本：2026-12-02

一、我们处理的信息
注册与使用服务时，可能处理学号或 QQ 号、昵称、头像、账号密码摘要、设备推送标识、你主动发布的内容和图片。使用教务功能时，还会按专项授权处理教务账号、认证凭证、课表、成绩、学籍相关信息。

二、处理目的与最小化
你登记的本科或研究生教务配置用于跨设备同步和判断试卷库、集市发布、食堂评价等校内功能资格。删除最后一项配置后，这些功能将关闭。登记学号不会自动授权读取个人教务资料。
校园猫仅受理沈阳理工大学浑南校区的目击。选择识别时，App 会把去掉拍摄元数据的照片、约百米的拍摄地点及其来源提交本站核验；照片附有水平定位误差时一并用于校界核验。只有主动选择“定位并拍照”才在打开相机前、拍摄返回后各取一次前台位置；照片没有自带地点时，用这两次约百米的测量、精度及时间窗口核验是否在同一现场。起点和窗口仅用于当次核验，不入库。不读后台轨迹，不以补传时的设备位置替代相册拍摄地。校界数据 © OpenStreetMap 贡献者（ODbL），详见 https://www.openstreetmap.org/copyright 。无地点、校外和校界不确定的请求不进入识别队列及图鉴。通过核验的近似地点仅随私有识别任务暂存，默认不写入公开投稿；主动选择附上后，才随归档目击公开，撤回或下架时移除。视觉网关不接收地点字段。
查看目击列表不初始化高德。点“同意并显示高德地图”后，Android 和 iOS 通过高德原生地图 SDK 展示公开近似点；网页按需加载高德 JS API。本服务不开启地图 SDK 的用户定位层、导航或后台定位。
失物招领随帖子公开你主动填写的事发时间、校内地点及选填的预设片区。只有同意显示底图后才启用高德，向高德提供预设片区的近似点及地图运行信息，不提供手填地点、事发时间、账号或草稿。手动填写地点无需开启地图或设备定位。
账号信息用于身份认证和服务提供；设备推送标识仅用于消息提醒；教务数据仅用于已启用的教务功能。服务端 verify-only 核验时，教务密码仅在本次 HTTPS 请求中经由服务端用于学校身份核验，不持久化保存。密码、Cookie 和会话令牌不出现在个人数据导出文件中。

三、保存期限
账号信息保存至账号注销或实现服务目的所需的期限；安全日志和必要审计记录按适用法律留存。教务授权撤回或账号注销后，服务端将清除教务凭证和绑定状态。

四、你的权利
你可以在“隐私与数据权利”中直接查阅账户资料和授权记录、导出个人数据，申请更正或删除特定信息、内容并查看处理状态。

五、联系信息
${AppContacts.legalContactText}

个人信息保护请求可在“隐私与数据权利”中提交并查看处理状态。
''',
  );

  static const communityRules = LegalDocument(
    id: 'community_rules',
    title: '社区规则',
    summary: '内容发布、二手交易与互动行为要求',
    requiredForRegistration: false,
    body: '''
版本：2026-09-22

不得发布违法违规、侵犯隐私、侮辱诽谤、诈骗、色情低俗、暴力恐怖、违禁交易或侵犯知识产权的内容。发布他人信息、照片、联系方式或试卷资料前，应取得合法授权。

二手交易仅用于信息交流。请自行核验交易对象与商品，不要在平台外泄露密码、验证码或支付凭证。平台可依据举报和审核规则处理违规内容，并向内容发布者说明处置理由和申诉渠道。
''',
  );

  static const minorProtection = LegalDocument(
    id: 'minor_protection',
    title: '未成年人保护规则',
    summary: '未成年人使用、内容与个人信息保护要求',
    requiredForRegistration: false,
    body: '''
版本：2026-09-22

如你是未成年人，请在监护人同意和指导下使用服务。我们不以未成年人为对象开展不适当营销；发现可能危害未成年人身心健康或侵犯其个人信息的内容时，可采取限制展示、删除、账号限制等措施。

监护人可通过“隐私与数据权利”直接查阅相关账户资料，或提交删除、处理未成年人相关个人信息的请求。
''',
  );

  static const contentComplaintRules = LegalDocument(
    id: 'content_complaint_rules',
    title: '投诉举报规则',
    summary: '举报入口、审核处理与申诉机制',
    requiredForRegistration: false,
    body: '''
版本：2026-09-22

对帖子和评论可使用应用内举报入口提交理由。管理员会记录处理结论；必要时可删除或限制内容。内容被处置后，发布者可以通过应用内申诉流程请求复核。

涉及紧急违法风险、未成年人安全或个人信息泄露时，请通过应用内举报入口反馈。
''',
  );

  static const sdkDisclosure = LegalDocument(
    id: 'sdk_disclosure',
    title: '第三方服务说明',
    summary: '推送、图片选择、WebView 与可选 AI 服务的处理说明',
    requiredForRegistration: false,
    body: '''
版本：2026-12-02

一、极光推送
远程消息推送默认关闭。只有你主动开启并确认推送处理摘要后，应用才初始化极光 SDK、获取 Registration ID 并上传设备标识。服务端仅按已认证账号登记的设备 Registration ID 投递消息，不使用用户可自行声明的 Alias。当前版本一个账号仅支持一台设备接收远程消息，后启用设备会替换此前设备；关闭入口在“消息与通知”。

二、图片选择与裁剪
仅在你主动选图（包括识猫）时访问所选照片。图片会在上传前由你选择，上传后用于展示你发布的内容。

校园猫与失物招领地图服务提供者为北京高德图强科技有限公司。Android 使用高德地图 SDK，iOS 使用高德地图 SDK 及无 IDFA 的基础库，网页使用高德 JS API。目的为显示公开近似目击点和预设校内片区、绘制地图及处理手势。启用后 SDK 按系统、权限和实际功能处理地图视野、网络及 IP 信息、设备型号、操作系统、显示参数、应用标识和使用交互信息；厂商完整数据类别及说明见 https://lbs.amap.com/pages/privacy/ 。本服务不向高德传递猫咪照片、投稿账号、私有草稿或用户填写的事发时间与地点，不调用高德定位或搜索接口。可直接浏览列表或手填地点。

三、教务 WebView
教务网页仅在你主动使用相关功能时加载，并按专项授权使用必要的登录状态。本机直连时学校会话材料保存在设备安全存储或内存中。原教务入口登录成功后会自动登记绑定；发现服务器记录缺失时自动补交。核验时仅通过 HTTPS 临时发送当前学校会话至 SYLUlive 服务端，由其向固定学校入口核对本人学号，不上传本机保存的密码，不在服务端保存学校会话。服务端只保存学号、教务类型、核验方式、时间和绑定状态。只有学校返回并被服务端核验的身份才构成可信绑定。旧兼容部署可能仍有远端凭据策略，你可以在教务功能中清除本机会话或解除绑定。

四、课表通知识别与提示词
在课表选择“识别并预览”时，所选通知文字、图片副本、参考日期和主动选择的班级会经本站发送至模型服务。确认预览后课程才保存到本机。使用“粘贴 JSON”时，应用生成提示词并由你自行复制到所选择的外部 AI 服务，再将标准 JSON 导回 App。提示词默认不包含班级号；你可主动选择加入班级号。复制后内容由对应外部服务商按照其规则处理。
''',
  );

  static const eduDataConsent = LegalDocument(
    id: 'edu_data_consent',
    title: '教务数据专项授权',
    summary: '教务认证、凭证保存、课表成绩读取及撤回方式',
    eduOnly: true,
    body: '''
版本：2026-09-30

教务登录和身份核验会按你选择的功能使用不同凭据路径：

一、本机直连与自动登记。设备直接向学校系统提交教务账号和密码。学校会话按你的设置保存在本机安全存储或内存中；原教务入口登录成功后自动登记绑定，已有本机绑定而服务器记录缺失时自动补交。为确认真实身份，本次会话 Cookie 和必要的学校会话路径通过 HTTPS 临时发送至 SYLUlive 服务端，由服务端向固定学校入口读取本人学号并核对。此过程不上传本机保存的密码，不在服务端持久化学校会话、原始网页或完整学籍资料，不向 AI 提供凭据。服务端只保存学号、教务类型、核验方式、时间和绑定状态；本机标记或客户端声明本身不授予身份权限。

二、服务端 verify-only 身份核验。若当前功能使用此方式，教务密码会通过本次 HTTPS 请求发送至 SYLUlive 服务端，并仅用于本次学校身份核验；服务端不持久化保存该密码或学校会话。新身份路径只保存核验后的教务身份和绑定状态。

旧兼容部署可能仍保存提供既有功能所需的远端凭据。你可以在教务功能中清除本机会话或解除绑定。

处理目的仅限教务功能和身份核验，不用于公开展示、广告营销或向无关用户提供。你可以在教务功能入口清除本机会话或解除绑定；旧兼容部署的远端凭据清理失败时会进入重试任务。
''',
  );

  static const all = <LegalDocument>[
    userAgreement,
    privacyPolicy,
    communityRules,
    minorProtection,
    contentComplaintRules,
    sdkDisclosure,
    eduDataConsent,
  ];

  static LegalDocument byId(String id) =>
      all.firstWhere((document) => document.id == id);
}
