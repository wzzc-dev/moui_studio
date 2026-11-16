///|
/// 内置教学样例：三个完整应用域（点名册 / 口算训练营 / 班级小卖部）
/// + 最小组件。样例是 IDE 模板库与新建工程的起点内容。
/// 每个 handler 都带双语 note（可读性契约的活样板）。

///|
/// 最小组件：按钮改标签。
pub fn sample_hello() -> @ir.StudioProgram {
  {
    version: 1,
    window: @ir.WindowSpec::{
      title: "问候",
      width: 640,
      height: 480,
      timer_interval: 0,
      back_color: "",
    },
    controls: [
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 1,
        kind: @ir.Label,
        name: "显示",
        text: "",
        x: 260,
        y: 160,
        width: 220,
        height: 32,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 2,
        kind: @ir.Button,
        name: "按钮",
        text: "点我",
        x: 260,
        y: 220,
        width: 100,
        height: 32,
        items: [],
      },
    ],
    variables: [],
    handlers: [
      @ir.Handler::{
        control_name: "按钮",
        event: @ir.OnClick,
        note_zh: "点击按钮后在标签上显示问候语",
        note_en: "show a greeting on the label when clicked",
        body: [
          @ir.Call("set_text", [
            @ir.Var("显示"),
            @ir.StrLit("你好，MoUI Studio！"),
          ]),
        ],
      },
    ],
    functions: [],
    structs: [],
    enums: [],
  }
}

///|
/// 点名册：随机抽一位同学（随机数 + 列表框取行）。
pub fn sample_roll_call() -> @ir.StudioProgram {
  {
    version: 1,
    window: @ir.WindowSpec::{
      title: "班级点名册",
      width: 640,
      height: 480,
      timer_interval: 0,
      back_color: "",
    },
    controls: [
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 1,
        kind: @ir.Label,
        name: "结果",
        text: "点击按钮开始点名",
        x: 20,
        y: 20,
        width: 300,
        height: 36,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 2,
        kind: @ir.ListBox,
        name: "名单",
        text: "",
        x: 360,
        y: 20,
        width: 160,
        height: 150,
        items: ["张三", "李四", "王五", "赵六", "钱七"],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 3,
        kind: @ir.Button,
        name: "点名按钮",
        text: "随机点名",
        x: 20,
        y: 320,
        width: 120,
        height: 36,
        items: [],
      },
    ],
    variables: [],
    handlers: [
      @ir.Handler::{
        control_name: "点名按钮",
        event: @ir.OnClick,
        note_zh: "按名单行数取随机序号，把对应同学显示到结果标签",
        note_en: "pick a random row index and show that student on the result label",
        body: [
          @ir.Declare("人数", @ir.Call("row_count", [@ir.Var("名单")])),
          @ir.Declare("序号", @ir.Call("random", [@ir.Var("人数")])),
          @ir.Call("set_text", [
            @ir.Var("结果"),
            @ir.Call("row_at", [@ir.Var("名单"), @ir.Var("序号")]),
          ]),
        ],
      },
    ],
    functions: [],
    structs: [],
    enums: [],
  }
}

///|
/// 口算训练营：随机出题 + 批改（分支教学样本）。
pub fn sample_drill() -> @ir.StudioProgram {
  {
    version: 1,
    window: @ir.WindowSpec::{
      title: "口算训练营",
      width: 640,
      height: 480,
      timer_interval: 0,
      back_color: "",
    },
    controls: [
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 1,
        kind: @ir.Label,
        name: "题目",
        text: "点击「出一新题」开始",
        x: 20,
        y: 20,
        width: 320,
        height: 36,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 2,
        kind: @ir.TextField,
        name: "答案框",
        text: "",
        x: 20,
        y: 70,
        width: 140,
        height: 32,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 3,
        kind: @ir.Button,
        name: "出题按钮",
        text: "出一新题",
        x: 180,
        y: 70,
        width: 110,
        height: 32,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 4,
        kind: @ir.Button,
        name: "批改按钮",
        text: "批改",
        x: 20,
        y: 120,
        width: 90,
        height: 32,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 5,
        kind: @ir.Label,
        name: "判定",
        text: "",
        x: 130,
        y: 120,
        width: 220,
        height: 32,
        items: [],
      },
    ],
    variables: [
      @ir.Variable::{ name: "第一个数", init: "0", },
      @ir.Variable::{ name: "第二个数", init: "0", },
    ],
    handlers: [
      @ir.Handler::{
        control_name: "出题按钮",
        event: @ir.OnClick,
        note_zh: "随机出两个 20 以内的数，拼成加法题目并清空答案框",
        note_en: "roll two numbers under 20, render an addition problem, clear the answer",
        body: [
          @ir.Assign("第一个数", @ir.Call("random", [@ir.IntLit(20)])),
          @ir.Assign("第二个数", @ir.Call("random", [@ir.IntLit(20)])),
          @ir.Call("set_text", [
            @ir.Var("题目"),
            @ir.Binary(
              @ir.Add,
              @ir.Binary(
                @ir.Add,
                @ir.Call("to_text", [@ir.Var("第一个数")]),
                @ir.StrLit(" + "),
              ),
              @ir.Binary(
                @ir.Add,
                @ir.Call("to_text", [@ir.Var("第二个数")]),
                @ir.StrLit(" = ?"),
              ),
            ),
          ]),
          @ir.Call("set_text", [@ir.Var("答案框"), @ir.StrLit("")]),
        ],
      },
      @ir.Handler::{
        control_name: "批改按钮",
        event: @ir.OnClick,
        note_zh: "比较答案框数值与两数之和，判定标签显示对错",
        note_en: "compare the answer box with the sum and show right or wrong",
        body: [
          @ir.If(
            @ir.Binary(
              @ir.Eq,
              @ir.Call("get_number", [@ir.Var("答案框")]),
              @ir.Binary(
                @ir.Add,
                @ir.Var("第一个数"),
                @ir.Var("第二个数"),
              ),
            ),
            [
              @ir.Call("set_text", [
                @ir.Var("判定"),
                @ir.StrLit("答对了！"),
              ]),
            ],
            [],
            [@ir.Call("set_text", [@ir.Var("判定"), @ir.StrLit("再想想")])],
          ),
        ],
      },
    ],
    functions: [],
    structs: [],
    enums: [],
  }
}

///|
/// 班级小卖部：表格商品 + 营业额 + 提交数据闸门（安全叙事样本）。
pub fn sample_store() -> @ir.StudioProgram {
  {
    version: 1,
    window: @ir.WindowSpec::{
      title: "班级小卖部",
      width: 640,
      height: 480,
      timer_interval: 0,
      back_color: "",
    },
    controls: [
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 1,
        kind: @ir.Table,
        name: "商品表",
        text: "",
        x: 20,
        y: 20,
        width: 240,
        height: 130,
        items: ["铅笔 1元", "橡皮 2元", "笔记本 5元"],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 2,
        kind: @ir.Label,
        name: "营业额标签",
        text: "营业额：0",
        x: 20,
        y: 170,
        width: 240,
        height: 32,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 3,
        kind: @ir.Button,
        name: "卖铅笔",
        text: "卖一支铅笔",
        x: 20,
        y: 210,
        width: 130,
        height: 34,
        items: [],
      },
      @ir.Control::{
        props: @ir.ControlProps::default(),
        id: 4,
        kind: @ir.Button,
        name: "记账",
        text: "提交营业额",
        x: 170,
        y: 210,
        width: 130,
        height: 34,
        items: [],
      },
    ],
    variables: [@ir.Variable::{ name: "营业额", init: "0", }],
    handlers: [
      @ir.Handler::{
        control_name: "卖铅笔",
        event: @ir.OnClick,
        note_zh: "每卖一支铅笔营业额加一，并刷新营业额标签",
        note_en: "add one to revenue per pencil sold and refresh the label",
        body: [
          @ir.Assign(
            "营业额",
            @ir.Binary(@ir.Add, @ir.Var("营业额"), @ir.IntLit(1)),
          ),
          @ir.Call("set_text", [
            @ir.Var("营业额标签"),
            @ir.Binary(
              @ir.Add,
              @ir.StrLit("营业额："),
              @ir.Call("to_text", [@ir.Var("营业额")]),
            ),
          ]),
        ],
      },
      @ir.Handler::{
        control_name: "记账",
        event: @ir.OnClick,
        note_zh: "把营业额提交到班级账本；提交前程序会停下等用户确认",
        note_en: "submit revenue to the class ledger; the program pauses for confirmation",
        body: [
          @ir.Call("submit_data", [
            @ir.Var("营业额"),
            @ir.StrLit("班级账本"),
          ]),
          @ir.Call("message_box", [@ir.StrLit("已提交，等待老师确认")]),
        ],
      },
    ],
    functions: [],
    structs: [],
    enums: [],
  }
}

///|
/// 全部内置样例（IDE 模板库按顺序展示）。
pub fn all_samples() -> Array[@ir.StudioProgram] {
  [sample_hello(), sample_roll_call(), sample_drill(), sample_store()]
}

///|
/// 从程序构造「全量构建」提案（假模型与测试共用）。
pub fn proposal_from_program(
  program : @ir.StudioProgram,
  summary_zh : String,
  summary_en : String,
) -> ProposalV1 {
  ProposalV1::{
    version: PROPOSAL_VERSION,
    summary_zh,
    summary_en,
    window: Some(program.window),
    controls_add: program.controls,
    controls_update: [],
    controls_remove: [],
    variables_add: program.variables,
    variables_update: [],
    variables_remove: [],
    handlers_add: program.handlers,
    handlers_update: [],
    handlers_remove: [],
    open_handler: None,
  }
}

///|
/// 真实模型 system prompt：讲清 schema 与纪律（只产提案，不产源码）。
pub fn proposal_system_prompt() -> String {
  "You generate MoUI Studio program proposals as JSON only. A proposal patches a program: {version:1, summary:{zh,en}, window?, controls:{add,update,remove}, variables:{add,update,remove}, handlers:{add,update,remove}, open_handler?}. Controls: kind in button|label|text_field|check_box|list_box|table, with name/text/x/y/width/height/items. Each control may carry an optional props object {font_size:int, bold:bool, text_color:'#RRGGBB', back_color:'#RRGGBB', align:'start'|'center'|'end', visible:bool, disabled:bool} — include it only when the user asks for styling (size/colors); omit otherwise. Events: on_click, on_change. Statements use ops declare/assign/if/count_loop/while/break/call with expression trees {t:num|str|bool|var|not|neg|bin|call}. Builtins: message_box, set_text, append_row, get_text, get_number, to_text, text_length, contains, random, row_count, row_at, selected_row (functions/commands) and ask, submit_data (gates). Every added or updated handler MUST include note {zh,en} explaining intent. Names must be self-explanatory. Use add for new objects; update and remove MUST reference exact names that already exist in the current program (never invent or rename). Never output source code; only the proposal JSON. After the JSON, add a line PLAN: followed by 2-6 short numbered steps describing what you will do, in the user's language (each step one line, no extra prose)."
}

///|
/// 真实模型的用户 prompt：**先给当前程序，再给诉求**。
///
/// 没有程序上下文时模型只能凭空发明控件名——「把按钮文案改成 X」会被
/// 当成新控件追加（实测缺陷：ask 说的是修改，落下的 diff 却是 + 新按钮）。
/// 提案是对现有 IR 的 patch，patch 前必须先看到 patch 对象；这里用的
/// 就是落盘同款编码，模型看到的名字与用户看到的名字逐字一致。
pub fn proposal_user_prompt(
  program : @ir.StudioProgram,
  request : String,
) -> String {
  "Current program (JSON IR):\n" +
  @codec.encode_program(program) +
  "\n\nUser request:\n" +
  request
}

///|
/// 修复模式的 system prompt：与生成同一条提案 schema，但任务是**修复**——
/// 用户的代码草稿有语法/结构问题，把草稿的意图改写成合法语句，以
/// handlers.update 的形式交付（可审查 diff 卡，采纳/拒绝由人决定）。
/// 严禁整程序重写：只动目标子程序，其余对象保持原样。
pub fn repair_system_prompt() -> String {
  "You repair a MoUI Studio handler whose edited source draft is broken. Reply with a MoUI Studio proposal JSON only (same schema as proposals: {version:1, summary:{zh,en}, window?, controls:{add,update,remove}, variables:{add,update,remove}, handlers:{add,update,remove}, open_handler?}). Fix ONLY the target handler: put the corrected statements in handlers.update for that exact handler (same control_name and event), preserving the draft's intent. Statements use ops declare/assign/if/count_loop/while/break/call with expression trees {t:num|str|bool|var|not|neg|bin|call}. Builtins: message_box, set_text, append_row, get_text, get_number, to_text, text_length, contains, random, row_count, row_at, selected_row and ask, submit_data (gates). The updated handler MUST include note {zh,en}. Do not add, update or remove any other object unless the fix strictly requires it. Never output source code; only the proposal JSON. After the JSON, add a line PLAN: followed by 2-4 short numbered steps describing the fix, in the user's language."
}

///|
/// 修复模式的用户 prompt：当前程序 IR + 目标子程序身份 + **用户草稿原文**
/// + 语法诊断。草稿是修复的对象——没有它模型只能凭 IR 重新发明；诊断
/// （行号 + 消息，可能为空）告诉模型问题在哪。
pub fn repair_user_prompt(
  program : @ir.StudioProgram,
  handler : @ir.Handler,
  draft : String,
  diagnostic : String,
) -> String {
  let diagnostic_text = if diagnostic.trim() == "" {
    "(no syntax diagnostic reported)"
  } else {
    diagnostic
  }
  "Current program (JSON IR):\n" +
  @codec.encode_program(program) +
  "\n\nHandler to repair: control_name=" +
  handler.control_name +
  " event=" +
  handler.event.tag() +
  "\n\nThe user's edited draft (may be syntactically invalid):\n" +
  draft +
  "\n\nSyntax diagnostic:\n" +
  diagnostic_text +
  "\n\nProduce a repair proposal that fixes the draft while keeping its intent."
}
