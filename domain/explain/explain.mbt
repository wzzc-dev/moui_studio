///|
/// 本地确定性讲解器：把 IR 事件子程序讲成「人话」markdown。
///
/// 纯函数、零 IO、零模型：讲解文本完全由程序结构推导（语句遍历 +
/// 内建语义表），同一段程序在任何机器上产出逐字节相同的结果——这正是
/// composer「解释」模式的唯一实现路径：**不需要也不读取 provider 凭据**，
/// Web / 无 key 环境同样可用。
///
/// 输出只使用 Studio markdown 子集（标题/段落/无序列表/行内代码/粗体），
/// 由 `services/markdown` 的投影解析、AI 转录卡渲染。

///|
/// 讲解语言：跟随界面语言（与 DSL 关键字切换同一语义面）。
pub(all) enum ExplainLang {
  Zh
  En
}

///|
/// 讲解事件子程序：标题 + 意图 + 逐步人话 + 副作用清单 + 结构统计。
pub fn explain_handler(
  program : @ir.StudioProgram,
  handler : @ir.Handler,
  lang : ExplainLang,
) -> String {
  let w = ExplainWriter::{ lang, program, buf: StringBuilder(), }
  w.write_handler(handler)
  w.buf.to_string()
}

///|
/// 写入器：携带语言与整程序（控件/函数查表用）。
priv struct ExplainWriter {
  lang : ExplainLang
  program : @ir.StudioProgram
  buf : StringBuilder
}

///|
/// 子写入器（表达式局部渲染用）。
fn ExplainWriter::spawn(self : ExplainWriter) -> ExplainWriter {
  { lang: self.lang, program: self.program, buf: StringBuilder(), }
}

///|
/// 事件子程序标题：`### 「开始」按钮 · 被点击时`（窗体级事件不带控件名）。
fn ExplainWriter::write_handler(
  self : ExplainWriter,
  handler : @ir.Handler,
) -> Unit {
  self.buf.write_string("### ")
  self.buf.write_string(self.subject(handler))
  self.buf.write_string(" · ")
  match self.lang {
    Zh => self.buf.write_string(event_title_zh(handler.event))
    En => self.buf.write_string(event_title_en(handler.event))
  }
  self.buf.write_string("\n\n")
  match self.lang {
    Zh => {
      if handler.note_zh != "" {
        self.buf.write_string("**意图：**")
        self.buf.write_string(handler.note_zh)
        self.buf.write_string("\n\n")
      }
      if handler.body.length() == 0 {
        self.buf.write_string(
          "这个子程序现在是空的——没有任何语句。",
        )
        self.buf.write_string("\n\n")
        self.write_stats_zh(handler)
        return
      }
      self.buf.write_string("它会按顺序做这些事：\n\n")
    }
    En => {
      if handler.note_en != "" {
        self.buf.write_string("**Intent:** ")
        self.buf.write_string(handler.note_en)
        self.buf.write_string("\n\n")
      }
      if handler.body.length() == 0 {
        self.buf.write_string(
          "This handler is empty — it has no statements yet.",
        )
        self.buf.write_string("\n\n")
        self.write_stats_en(handler)
        return
      }
      self.buf.write_string("It does the following, in order:\n\n")
    }
  }
  self.write_steps(handler.body, "0")
  self.buf.write_string("\n")
  match self.lang {
    Zh => {
      self.write_effects_zh(handler)
      self.write_stats_zh(handler)
    }
    En => {
      self.write_effects_en(handler)
      self.write_stats_en(handler)
    }
  }
}

///|
/// 主体称呼：控件显示名（有 text 用 text，没有用名字）或窗体本身。
fn ExplainWriter::subject(
  self : ExplainWriter,
  handler : @ir.Handler,
) -> String {
  if handler.control_name == "" {
    return match self.lang {
      Zh => "窗体"
      En => "Window"
    }
  }
  match self.find_control(handler.control_name) {
    Some(control) => {
      let shown = if control.text != "" { control.text } else { control.name }
      match self.lang {
        Zh => "「\{shown}」\{kind_zh(control.kind)}（`\{control.name}`）"
        En => "\{kind_en(control.kind)} \"\{shown}\" (`\{control.name}`)"
      }
    }
    None =>
      match self.lang {
        Zh => "「\{handler.control_name}」"
        En => "\"\{handler.control_name}\""
      }
  }
}

///|
fn ExplainWriter::find_control(
  self : ExplainWriter,
  name : String,
) -> @ir.Control? {
  for control in self.program.controls {
    if control.name == name {
      return Some(control)
    }
  }
  None
}

///|
fn event_title_zh(event : @ir.EventKind) -> String {
  match event {
    OnClick => "被点击时"
    OnChange => "内容改变时"
    OnInputDone => "输入完成时"
    OnTimer => "定时器每一拍"
    OnBroadcast => "收到广播时"
    OnStart => "程序启动时"
  }
}

///|
fn event_title_en(event : @ir.EventKind) -> String {
  match event {
    OnClick => "when clicked"
    OnChange => "when its value changes"
    OnInputDone => "when input finishes"
    OnTimer => "on every timer tick"
    OnBroadcast => "when a broadcast arrives"
    OnStart => "when the program starts"
  }
}

///|
fn kind_zh(kind : @ir.ControlKind) -> String {
  match kind {
    Button => "按钮"
    Label => "标签"
    TextField => "输入框"
    CheckBox => "选择框"
    ListBox => "列表框"
    Table => "表格"
    Dropdown => "下拉框"
    ProgressBar => "进度条"
    Image => "图片"
  }
}

///|
fn kind_en(kind : @ir.ControlKind) -> String {
  match kind {
    Button => "button"
    Label => "label"
    TextField => "text field"
    CheckBox => "check box"
    ListBox => "list box"
    Table => "table"
    Dropdown => "dropdown"
    ProgressBar => "progress bar"
    Image => "image"
  }
}

///|
/// 逐语句写成带层级编号的列表项（`**2.1** …`），嵌套体接在后面。
/// 顶层前缀传 `"0"`，所以第一步是 `**0.1**`——与任何用户可见的行号无关，
/// 纯粹为了层级可读。
fn ExplainWriter::write_steps(
  self : ExplainWriter,
  body : Array[@ir.Stmt],
  prefix : String,
) -> Unit {
  for index, stmt in body {
    let number = "\{prefix}.\{index + 1}"
    self.buf.write_string("- **")
    self.buf.write_string(number)
    self.buf.write_string("** ")
    self.write_stmt(stmt)
    self.buf.write_string("\n")
    match stmt {
      @ir.If(_, then_body, else_ifs, else_body) => {
        self.write_steps(then_body, number)
        for arm_index, arm in else_ifs {
          let (cond, arm_body) = arm
          self.write_cond_arm(cond, arm_body, number, arm_index)
        }
        if else_body.length() > 0 {
          self.write_else_steps(else_body, number)
        }
      }
      @ir.CountLoop(_, _, loop_body) => self.write_steps(loop_body, number)
      @ir.ForEach(_, _, loop_body) => self.write_steps(loop_body, number)
      @ir.WhileLoop(_, loop_body) => self.write_steps(loop_body, number)
      @ir.Match(_, arms, else_body) => {
        for arm in arms {
          self.write_match_arm(arm, number)
        }
        if else_body.length() > 0 {
          self.write_else_steps(else_body, number)
        }
      }
      _ => ()
    }
  }
}

///|
/// else-if 臂：步骤文本 `否则如果 …，则：` + 嵌套体（编号 `n.e1`、`n.e2`…）。
fn ExplainWriter::write_cond_arm(
  self : ExplainWriter,
  cond : @ir.Expr,
  body : Array[@ir.Stmt],
  prefix : String,
  arm_index : Int32,
) -> Unit {
  let number = "\{prefix}.e\{arm_index + 1}"
  self.buf.write_string("- **")
  self.buf.write_string(number)
  self.buf.write_string("** ")
  match self.lang {
    Zh => {
      self.buf.write_string("否则如果 ")
      self.write_expr(cond)
      self.buf.write_string(" 成立，则：\n")
    }
    En => {
      self.buf.write_string("otherwise, if ")
      self.write_expr(cond)
      self.buf.write_string(":\n")
    }
  }
  self.write_steps(body, number)
}

///|
/// else 臂：步骤文本 `否则：` + 嵌套体（编号 `n.else`）。
fn ExplainWriter::write_else_steps(
  self : ExplainWriter,
  body : Array[@ir.Stmt],
  prefix : String,
) -> Unit {
  let number = "\{prefix}.else"
  self.buf.write_string("- **")
  self.buf.write_string(number)
  self.buf.write_string("** ")
  match self.lang {
    Zh => self.buf.write_string("否则，做：\n")
    En => self.buf.write_string("otherwise, do:\n")
  }
  self.write_steps(body, number)
}

///|
/// match 臂：步骤文本 `是 {case} 时，做：` + 嵌套体（编号 `n.{case}`）。
fn ExplainWriter::write_match_arm(
  self : ExplainWriter,
  arm : @ir.MatchArm,
  prefix : String,
) -> Unit {
  let number = "\{prefix}.\{arm.case_name}"
  self.buf.write_string("- **")
  self.buf.write_string(number)
  self.buf.write_string("** ")
  match self.lang {
    Zh => self.buf.write_string("值是 `\{arm.case_name}` 时，做：\n")
    En => self.buf.write_string("when the value is `\{arm.case_name}`, do:\n")
  }
  self.write_steps(arm.body, number)
}

///|
/// 单条语句的人话（不带编号前缀，结尾不加换行）。
fn ExplainWriter::write_stmt(self : ExplainWriter, stmt : @ir.Stmt) -> Unit {
  match stmt {
    @ir.Declare(name, expr) =>
      match self.lang {
        Zh => {
          self.buf.write_string("定义变量 `")
          self.buf.write_string(name)
          self.buf.write_string("`，初值是 ")
          self.write_expr(expr)
        }
        En => {
          self.buf.write_string("declare variable `")
          self.buf.write_string(name)
          self.buf.write_string("` with the initial value ")
          self.write_expr(expr)
        }
      }
    @ir.Assign(name, expr) =>
      match self.lang {
        Zh => {
          self.buf.write_string("把 ")
          self.write_expr(expr)
          self.buf.write_string(" 存进变量 `")
          self.buf.write_string(name)
          self.buf.write_string("`")
        }
        En => {
          self.buf.write_string("store ")
          self.write_expr(expr)
          self.buf.write_string(" into variable `")
          self.buf.write_string(name)
          self.buf.write_string("`")
        }
      }
    @ir.If(cond, _, _, _) =>
      match self.lang {
        Zh => {
          self.buf.write_string("如果 ")
          self.write_expr(cond)
          self.buf.write_string(" 成立，则：")
        }
        En => {
          self.buf.write_string("if ")
          self.write_expr(cond)
          self.buf.write_string(" then:")
        }
      }
    @ir.CountLoop(times, loop_var, _) => {
      match self.lang {
        Zh => {
          self.buf.write_string("重复 ")
          self.write_expr(times)
          self.buf.write_string(" 次")
        }
        En => {
          self.buf.write_string("repeat ")
          self.write_expr(times)
          self.buf.write_string(" times")
        }
      }
      match loop_var {
        Some(name) =>
          match self.lang {
            Zh =>
              self.buf.write_string("（序号依次存进变量 `\{name}`）")
            En => self.buf.write_string(" (the counter is stored in `\{name}`)")
          }
        None => ()
      }
      match self.lang {
        Zh => self.buf.write_string("：")
        En => self.buf.write_string(":")
      }
    }
    @ir.ForEach(list, item, _) =>
      match self.lang {
        Zh => {
          self.buf.write_string("把 ")
          self.write_expr(list)
          self.buf.write_string(
            " 里的每一项依次取出来，这一项叫 `",
          )
          self.buf.write_string(item)
          self.buf.write_string("`：")
        }
        En => {
          self.buf.write_string("go through every item in ")
          self.write_expr(list)
          self.buf.write_string(", calling it `")
          self.buf.write_string(item)
          self.buf.write_string("`:")
        }
      }
    @ir.WhileLoop(cond, _) =>
      match self.lang {
        Zh => {
          self.buf.write_string("只要 ")
          self.write_expr(cond)
          self.buf.write_string(" 成立，就一直重复：")
        }
        En => {
          self.buf.write_string("keep repeating as long as ")
          self.write_expr(cond)
          self.buf.write_string(" holds:")
        }
      }
    @ir.Break =>
      match self.lang {
        Zh => self.buf.write_string("跳出所在的循环")
        En => self.buf.write_string("break out of the enclosing loop")
      }
    @ir.Call(name, args) => self.write_call(name, args)
    @ir.SetIndex(list, index, value) =>
      match self.lang {
        Zh => {
          self.buf.write_string("把列表 `")
          self.buf.write_string(list)
          self.buf.write_string("` 的第 ")
          self.write_expr(index)
          self.buf.write_string(" 项改成 ")
          self.write_expr(value)
        }
        En => {
          self.buf.write_string("set item ")
          self.write_expr(index)
          self.buf.write_string(" of list `")
          self.buf.write_string(list)
          self.buf.write_string("` to ")
          self.write_expr(value)
        }
      }
    @ir.Return(expr) =>
      match expr {
        Some(value) =>
          match self.lang {
            Zh => {
              self.buf.write_string("结束子程序，把 ")
              self.write_expr(value)
              self.buf.write_string(" 作为结果交回")
            }
            En => {
              self.buf.write_string("finish and return ")
              self.write_expr(value)
              self.buf.write_string(" to the caller")
            }
          }
        None =>
          match self.lang {
            Zh => self.buf.write_string("到此结束")
            En => self.buf.write_string("finish here")
          }
      }
    @ir.Match(subject, _, _) =>
      match self.lang {
        Zh => {
          self.buf.write_string("按 ")
          self.write_expr(subject)
          self.buf.write_string(" 的值分派：")
        }
        En => {
          self.buf.write_string("dispatch on the value of ")
          self.write_expr(subject)
          self.buf.write_string(":")
        }
      }
  }
}

///|
/// 内建/自定义调用的语义化描述（与指令机里同名内建的语义一致）。
fn ExplainWriter::write_call(
  self : ExplainWriter,
  name : String,
  args : Array[@ir.Expr],
) -> Unit {
  let rendered : Array[String] = []
  for arg in args {
    let sub = self.spawn()
    sub.write_expr(arg)
    rendered.push(sub.buf.to_string())
  }
  let joined = join_code(rendered, ", ")
  let is_function = {
    let mut found = false
    for f in self.program.functions {
      if f.name == name {
        found = true
        break
      }
    }
    found
  }
  match self.lang {
    Zh => {
      let text = match name {
        "message_box" => "弹窗显示 \{joined}"
        "broadcast" => "广播消息 \{joined}"
        "append_list" =>
          "把第 2 个值加进第 1 个名字命名的列表：\{joined}"
        "set_text" => "把控件文字改成 \{joined}"
        "append_row" => "往控件追加一行 \{joined}"
        "wait" => "等待 \{joined}"
        "stop_all" => "停止整个程序"
        "ask" =>
          "弹窗提问 \{joined}，程序停下等用户回答（回答稍后用 `answer()` 取）"
        "submit_data" =>
          "把 \{joined} 外发——程序先暂停，等你在审计里确认后才会真正发出"
        _ =>
          if is_function {
            "调用自定义函数 `\{name}`（参数 \{joined}）"
          } else {
            "调用 `\{name}`（参数 \{joined}）"
          }
      }
      self.buf.write_string(text)
    }
    En => {
      let text = match name {
        "message_box" => "show a message box with \{joined}"
        "broadcast" => "broadcast the message \{joined}"
        "append_list" =>
          "append to the list named by the first argument: \{joined}"
        "set_text" => "set the control's text: \{joined}"
        "append_row" => "append a row to the control: \{joined}"
        "wait" => "wait for \{joined}"
        "stop_all" => "stop the whole program"
        "ask" =>
          "ask \{joined} and pause for the user's answer (read it later with `answer()`)"
        "submit_data" =>
          "submit \{joined} — the program pauses until you confirm in the audit"
        _ =>
          if is_function {
            "call the custom function `\{name}` (arguments \{joined})"
          } else {
            "call `\{name}` (arguments \{joined})"
          }
      }
      self.buf.write_string(text)
    }
  }
}

///|
/// 表达式渲染成行内代码片段（IR 规范形态：数字/字符串/名字/运算符）。
/// 复合节点（调用/列表/下标/负号）整体占一个代码跨段，参数按 raw 渲染，
/// 避免反引号嵌套（`row_count(`名单`)` 这类破碎输出）。
fn ExplainWriter::write_expr(self : ExplainWriter, expr : @ir.Expr) -> Unit {
  match expr {
    @ir.NumLit(value) => self.buf.write_string("`\{format_number(value)}`")
    @ir.IntLit(value) => self.buf.write_string("`\{value}`")
    @ir.StrLit(value) => self.buf.write_string("`\"\{value}\"`")
    @ir.BoolLit(value) =>
      match self.lang {
        Zh => self.buf.write_string(if value { "`真`" } else { "`假`" })
        En => self.buf.write_string(if value { "`true`" } else { "`false`" })
      }
    @ir.ListLit(items) => {
      self.buf.write_string("`[")
      self.write_args_raw(items)
      self.buf.write_string("]`")
    }
    @ir.Var(name) => self.buf.write_string("`\{name}`")
    @ir.Not(inner) =>
      match self.lang {
        Zh => {
          self.buf.write_string("`非 `")
          self.write_expr(inner)
        }
        En => {
          self.buf.write_string("`not `")
          self.write_expr(inner)
        }
      }
    @ir.Neg(inner) => {
      self.buf.write_string("`-")
      self.write_expr_raw(inner)
      self.buf.write_string("`")
    }
    @ir.Index(base, index) => {
      self.write_expr(base)
      self.buf.write_string("`[")
      self.write_expr_raw(index)
      self.buf.write_string("]`")
    }
    @ir.Binary(op, left, right) => {
      self.write_expr(left)
      self.buf.write_string(" `")
      self.buf.write_string(binop_text(op, self.lang))
      self.buf.write_string("` ")
      self.write_expr(right)
    }
    @ir.Call(name, args) => {
      self.buf.write_string("`\{name}(")
      self.write_args_raw(args)
      self.buf.write_string(")`")
    }
    @ir.FieldAccess(base, field) => {
      self.write_expr(base)
      self.buf.write_string("`.\{field}`")
    }
    @ir.EnumTag(enum_name, case_name) =>
      self.buf.write_string("`\{enum_name}::\{case_name}`")
  }
}

///|
/// raw 渲染：同一棵表达式树，但不产任何反引号（用于已在代码跨段内部）。
fn ExplainWriter::write_expr_raw(self : ExplainWriter, expr : @ir.Expr) -> Unit {
  match expr {
    @ir.NumLit(value) => self.buf.write_string(format_number(value))
    @ir.IntLit(value) => self.buf.write_string("\{value}")
    @ir.StrLit(value) => self.buf.write_string("\"\{value}\"")
    @ir.BoolLit(value) =>
      self.buf.write_string(
        if value {
          match self.lang {
            Zh => "真"
            En => "true"
          }
        } else {
          match self.lang {
            Zh => "假"
            En => "false"
          }
        },
      )
    @ir.ListLit(items) => {
      self.buf.write_string("[")
      self.write_args_raw(items)
      self.buf.write_string("]")
    }
    @ir.Var(name) => self.buf.write_string(name)
    @ir.Not(inner) =>
      match self.lang {
        Zh => {
          self.buf.write_string("非 ")
          self.write_expr_raw(inner)
        }
        En => {
          self.buf.write_string("not ")
          self.write_expr_raw(inner)
        }
      }
    @ir.Neg(inner) => {
      self.buf.write_string("-")
      self.write_expr_raw(inner)
    }
    @ir.Index(base, index) => {
      self.write_expr_raw(base)
      self.buf.write_string("[")
      self.write_expr_raw(index)
      self.buf.write_string("]")
    }
    @ir.Binary(op, left, right) => {
      self.write_expr_raw(left)
      self.buf.write_string(" \{binop_text(op, self.lang)} ")
      self.write_expr_raw(right)
    }
    @ir.Call(name, args) => {
      self.buf.write_string("\{name}(")
      self.write_args_raw(args)
      self.buf.write_string(")")
    }
    @ir.FieldAccess(base, field) => {
      self.write_expr_raw(base)
      self.buf.write_string(".\{field}")
    }
    @ir.EnumTag(enum_name, case_name) =>
      self.buf.write_string("\{enum_name}::\{case_name}")
  }
}

///|
/// 逗号分隔的 raw 参数列。
fn ExplainWriter::write_args_raw(
  self : ExplainWriter,
  args : Array[@ir.Expr],
) -> Unit {
  let mut index = 0
  for arg in args {
    if index > 0 {
      self.buf.write_string(", ")
    }
    self.write_expr_raw(arg)
    index = index + 1
  }
}

///|
fn binop_text(op : @ir.BinOp, lang : ExplainLang) -> String {
  if lang is Zh && (op is @ir.And || op is @ir.Or) {
    return if op is @ir.And { "且" } else { "或" }
  }
  op.canonical()
}

///|
/// 数值文本：整数值去掉小数尾（3.0 → 3），其余原样。
fn format_number(value : Double) -> String {
  if value == value.floor() && value.abs() < 1.0e15 {
    let whole = value.to_int64()
    return "\{whole}"
  }
  "\{value}"
}

///|
fn join_code(parts : Array[String], sep : String) -> String {
  let buf = StringBuilder()
  let mut index = 0
  for part in parts {
    if index > 0 {
      buf.write_string(sep)
    }
    buf.write_string(part)
    index = index + 1
  }
  buf.to_string()
}
