///|
/// 讲解器回归：同一程序两次讲解逐字节相同（确定性的含义），
/// 且中英双语产物各含关键语义段。
test "explain_handler is deterministic and bilingual" {
  let program : @ir.StudioProgram = {
    version: 1,
    window: @ir.WindowSpec::default(title="点名", width=640, height=480),
    controls: [
      {
        id: 1,
        kind: @ir.Button,
        name: "开始",
        text: "开始抽签",
        x: 10,
        y: 10,
        width: 80,
        height: 28,
        items: [],
        props: @ir.ControlProps::default(),
      },
    ],
    variables: [],
    handlers: [
      {
        control_name: "开始",
        event: @ir.OnClick,
        note_zh: "随机点一名学生",
        note_en: "pick a random student",
        body: [
          @ir.Declare("名单", @ir.StrLit("张三,李四")),
          @ir.If(
            @ir.Binary(
              @ir.Gt,
              @ir.Call("row_count", [@ir.Var("名单")]),
              @ir.IntLit(0),
            ),
            [@ir.Call("message_box", [@ir.Var("名单")])],
            [],
            [@ir.Call("ask", [@ir.StrLit("名单是空的")])],
          ),
        ],
      },
    ],
    functions: [],
    structs: [],
    enums: [],
  }
  let handler = program.handlers[0]
  let zh = @explain.explain_handler(program, handler, Zh)
  // 确定性：纯函数两次产出逐字节相同
  assert_eq(zh, @explain.explain_handler(program, handler, Zh))
  // 标题与意图
  assert_true(
    zh.contains("### 「开始抽签」按钮（`开始`） · 被点击时"),
  )
  assert_true(zh.contains("**意图：**随机点一名学生"))
  // 步骤编号与嵌套
  assert_true(
    zh.contains(
      "- **0.1** 定义变量 `名单`，初值是 `\"张三,李四\"`",
    ),
  )
  assert_true(
    zh.contains("- **0.2** 如果 `row_count(名单)` `>` `0` 成立，则："),
  )
  assert_true(zh.contains("- **0.2.1** 弹窗显示 `名单`"))
  assert_true(zh.contains("- **0.2.else** 否则，做："))
  assert_true(
    zh.contains("- **0.2.else.1** 弹窗提问 `\"名单是空的\"`"),
  )
  // 副作用清单：闸门 + 控件 + 统计 + 本地声明
  assert_true(
    zh.contains("**会停下来的地方：**`ask`（提问等回答）"),
  )
  assert_true(zh.contains("这是**本地确定性讲解**"))
  assert_true(zh.contains("4 条语句 · 1 个分支 · 0 处循环"))
  // 英文镜像
  let en = @explain.explain_handler(program, handler, En)
  assert_eq(en, @explain.explain_handler(program, handler, En))
  assert_true(
    en.contains("### button \"开始抽签\" (`开始`) · when clicked"),
  )
  assert_true(en.contains("**Intent:** pick a random student"))
  assert_true(
    en.contains(
      "- **0.1** declare variable `名单` with the initial value `\"张三,李四\"`",
    ),
  )
  assert_true(en.contains("local deterministic walkthrough"))
}

///|
/// 空子程序：不产步骤列表，但统计段如实说「空」。
test "explain_handler handles the empty handler" {
  let program : @ir.StudioProgram = {
    version: 1,
    window: @ir.WindowSpec::default(title="空", width=640, height=480),
    controls: [],
    variables: [],
    handlers: [
      {
        control_name: "",
        event: @ir.OnStart,
        note_zh: "",
        note_en: "",
        body: [],
      },
    ],
    functions: [],
    structs: [],
    enums: [],
  }
  let zh = @explain.explain_handler(program, program.handlers[0], Zh)
  assert_true(zh.contains("### 窗体 · 程序启动时"))
  assert_true(zh.contains("这个子程序现在是空的"))
  assert_true(zh.contains("（空子程序）"))
}
