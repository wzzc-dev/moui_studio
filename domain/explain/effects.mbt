///|
/// 副作用与结构统计：讲解尾部的「事实清单」段。
///
/// 这些段落回答读完步骤后的两个自然问题——「它会不会自己动外面的世界」
/// 与「这段程序有多大」。全部由 IR 推导，零模型参与。

///|
/// 程序片段的聚合事实（单次遍历收集）。
priv struct HandlerFacts {
  /// 会暂停等用户的调用：ask / submit_data 的规范名（按出现顺序）
  gates : Array[String]
  /// 语句里触碰到的控件名（set_text/append_row/get_text/get_number 的目标）
  controls : Array[String]
  /// 被写入的变量（declare/assign/set_index）
  writes : Array[String]
  /// 只读未写的变量
  mut reads : Array[String]
  /// 分支数（if）
  mut branches : Int32
  /// 循环数（计次/遍历/当型）
  mut loops : Int32
  /// 语句总数
  mut statements : Int32
}

///|
fn HandlerFacts::new() -> HandlerFacts {
  {
    gates: [],
    controls: [],
    reads: [],
    writes: [],
    branches: 0,
    loops: 0,
    statements: 0,
  }
}

///|
fn push_once(list : Array[String], item : String) -> Unit {
  if !list.contains(item) {
    list.push(item)
  }
}

///|
fn HandlerFacts::scan_stmt(self : HandlerFacts, stmt : @ir.Stmt) -> Unit {
  self.statements = self.statements + 1
  match stmt {
    @ir.Declare(name, expr) => {
      push_once(self.writes, name)
      self.scan_expr(expr)
    }
    @ir.Assign(name, expr) => {
      push_once(self.writes, name)
      self.scan_expr(expr)
    }
    @ir.SetIndex(list, index, value) => {
      push_once(self.writes, list)
      self.scan_expr(index)
      self.scan_expr(value)
    }
    @ir.If(cond, then_body, else_ifs, else_body) => {
      self.branches = self.branches + 1
      self.scan_expr(cond)
      self.scan_body(then_body)
      for arm in else_ifs {
        let (arm_cond, arm_body) = arm
        self.scan_expr(arm_cond)
        self.scan_body(arm_body)
      }
      self.scan_body(else_body)
    }
    @ir.CountLoop(times, _, body) => {
      self.loops = self.loops + 1
      self.scan_expr(times)
      self.scan_body(body)
    }
    @ir.ForEach(list, _, body) => {
      self.loops = self.loops + 1
      self.scan_expr(list)
      self.scan_body(body)
    }
    @ir.WhileLoop(cond, body) => {
      self.loops = self.loops + 1
      self.scan_expr(cond)
      self.scan_body(body)
    }
    @ir.Break => ()
    @ir.Return(expr) =>
      match expr {
        Some(value) => self.scan_expr(value)
        None => ()
      }
    @ir.Match(subject, arms, else_body) => {
      self.scan_expr(subject)
      for arm in arms {
        self.scan_body(arm.body)
      }
      self.scan_body(else_body)
    }
    @ir.Call(name, args) => {
      if name == "ask" || name == "submit_data" {
        push_once(self.gates, name)
      }
      // 控件目标：这四个内建的第一参数是控件名（Var/字面量都算）
      if name == "set_text" ||
        name == "append_row" ||
        name == "get_text" ||
        name == "get_number" {
        if args.length() > 0 {
          match args[0] {
            @ir.Var(control) => push_once(self.controls, control)
            @ir.StrLit(control) => push_once(self.controls, control)
            _ => ()
          }
        }
      }
      for arg in args {
        self.scan_expr(arg)
      }
    }
  }
}

///|
fn HandlerFacts::scan_body(self : HandlerFacts, body : Array[@ir.Stmt]) -> Unit {
  for stmt in body {
    self.scan_stmt(stmt)
  }
}

///|
fn HandlerFacts::scan_expr(self : HandlerFacts, expr : @ir.Expr) -> Unit {
  match expr {
    NumLit(_) | IntLit(_) | StrLit(_) | BoolLit(_) | EnumTag(_, _) => ()
    ListLit(items) =>
      for item in items {
        self.scan_expr(item)
      }
    @ir.Var(name) => push_once(self.reads, name)
    @ir.Not(inner) | @ir.Neg(inner) => self.scan_expr(inner)
    @ir.Index(base, index) => {
      self.scan_expr(base)
      self.scan_expr(index)
    }
    @ir.Binary(_, left, right) => {
      self.scan_expr(left)
      self.scan_expr(right)
    }
    @ir.Call(_, args) =>
      for arg in args {
        self.scan_expr(arg)
      }
    @ir.FieldAccess(base, _) => self.scan_expr(base)
  }
}

///|
fn HandlerFacts::of_handler(handler : @ir.Handler) -> HandlerFacts {
  let facts = HandlerFacts::new()
  facts.scan_body(handler.body)
  // 「读」取交「写」集：写过的不算只读
  let only_reads : Array[String] = []
  for name in facts.reads {
    if !facts.writes.contains(name) && !only_reads.contains(name) {
      only_reads.push(name)
    }
  }
  facts.reads = only_reads
  facts
}

///|
/// 尾部事实段（中文）。
fn ExplainWriter::write_effects_zh(
  self : ExplainWriter,
  handler : @ir.Handler,
) -> Unit {
  let facts = HandlerFacts::of_handler(handler)
  if facts.gates.length() > 0 {
    self.buf.write_string("**会停下来的地方：**")
    let mut index = 0
    for gate in facts.gates {
      if index > 0 {
        self.buf.write_string("、")
      }
      self.buf.write_string(
        if gate == "ask" {
          "`ask`（提问等回答）"
        } else {
          "`submit_data`（外发等确认）"
        },
      )
      index = index + 1
    }
    self.buf.write_string(
      "——程序在这些点暂停，直到你给出回答/确认。\n\n",
    )
  }
  if facts.controls.length() > 0 {
    self.buf.write_string("**碰到的控件：**")
    let mut index = 0
    for control in facts.controls {
      if index > 0 {
        self.buf.write_string("、")
      }
      self.buf.write_string("`\{control}`")
      index = index + 1
    }
    self.buf.write_string("\n\n")
  }
  let parts : Array[String] = []
  if facts.writes.length() > 0 {
    parts.push(
      "写入：\{join_code(facts.writes.map(name => "`\{name}`"), "、")}",
    )
  }
  if facts.reads.length() > 0 {
    parts.push(
      "只读：\{join_code(facts.reads.map(name => "`\{name}`"), "、")}",
    )
  }
  if parts.length() > 0 {
    self.buf.write_string(
      "**读写的变量：**\{join_code(parts, "；")}\n\n",
    )
  }
}

///|
/// 尾部事实段（英文）。
fn ExplainWriter::write_effects_en(
  self : ExplainWriter,
  handler : @ir.Handler,
) -> Unit {
  let facts = HandlerFacts::of_handler(handler)
  if facts.gates.length() > 0 {
    self.buf.write_string("**Where it pauses:** ")
    let mut index = 0
    for gate in facts.gates {
      if index > 0 {
        self.buf.write_string(", ")
      }
      self.buf.write_string(
        if gate == "ask" {
          "`ask` (question, waits for the answer)"
        } else {
          "`submit_data` (outbound, waits for your confirmation)"
        },
      )
      index = index + 1
    }
    self.buf.write_string(
      " — the program stops at these points until you answer/confirm.\n\n",
    )
  }
  if facts.controls.length() > 0 {
    self.buf.write_string("**Controls touched:** ")
    let mut index = 0
    for control in facts.controls {
      if index > 0 {
        self.buf.write_string(", ")
      }
      self.buf.write_string("`\{control}`")
      index = index + 1
    }
    self.buf.write_string("\n\n")
  }
  let parts : Array[String] = []
  if facts.writes.length() > 0 {
    parts.push(
      "writes: \{join_code(facts.writes.map(name => "`\{name}`"), ", ")}",
    )
  }
  if facts.reads.length() > 0 {
    parts.push(
      "reads: \{join_code(facts.reads.map(name => "`\{name}`"), ", ")}",
    )
  }
  if parts.length() > 0 {
    self.buf.write_string("**Variables:** \{join_code(parts, "; ")}\n\n")
  }
}

///|
/// 结构统计（中文）：语句/分支/循环计数收尾。
fn ExplainWriter::write_stats_zh(
  self : ExplainWriter,
  handler : @ir.Handler,
) -> Unit {
  let facts = HandlerFacts::of_handler(handler)
  let shape = if handler.body.length() == 0 {
    "（空子程序）"
  } else {
    "共 \{facts.statements} 条语句 · \{facts.branches} 个分支 · \{facts.loops} 处循环"
  }
  self.buf.write_string(
    "---\n\n\{shape}。这是**本地确定性讲解**：直接由程序结构推导，不经过模型、不需要密钥。\n",
  )
}

///|
/// 结构统计（英文）。
fn ExplainWriter::write_stats_en(
  self : ExplainWriter,
  handler : @ir.Handler,
) -> Unit {
  let facts = HandlerFacts::of_handler(handler)
  let shape = if handler.body.length() == 0 {
    "(empty handler)"
  } else {
    "\{facts.statements} statements · \{facts.branches} branches · \{facts.loops} loops"
  }
  self.buf.write_string(
    "---\n\n\{shape}. This is a **local deterministic walkthrough**: derived directly from the program structure — no model, no API key involved.\n",
  )
}
