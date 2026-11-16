///|
/// 代码情报（切片 H）：补全与跳转声明。
///
/// 为什么不做 LSP：本视图编辑的是 **DSL 源码**（IR 的渲染投影），不是
/// 自由 MoonBit——DSL 的「语言服务器」就是域包本身：关键字表、内建目录、
/// 草稿分词器与 IR 全部在进程内。Ctrl+Space 补全与「跳到声明」直接读
/// 这些结构，零网络零子进程。
///
/// 出壳说明：不读 app Model；语言、控件名、草稿由壳显式传入。

///|
/// 按换行切分（保留空行——行号必须与真实行一一对应，
/// 否则 IR 行映射与光标位置会错位）。
pub fn split_line_texts(source : String) -> Array[String] {
  let lines : Array[String] = []
  let buf = StringBuilder()
  for c in source {
    if c == '\n' {
      lines.push(buf.to_string())
      buf.reset()
    } else if c != '\r' {
      buf.write_char(c)
    }
  }
  lines.push(buf.to_string())
  if lines.length() == 1 && lines[0] == "" {
    []
  } else {
    lines
  }
}

///|
/// 代码词字符判定（标识符；中文/ASCII 同口径）：
/// 非 ASCII（CJK 等）一律算词字符，ASCII 认字母/数字/下划线。
pub fn is_code_word_char(c : Char) -> Bool {
  let code = c.to_int()
  code >= 0x80 ||
  (code >= 0x30 && code <= 0x39) ||
  (code >= 0x41 && code <= 0x5A) ||
  (code >= 0x61 && code <= 0x7A) ||
  code == 0x5F
}

///|
/// 光标处的词（标识符；中文/ASCII 同口径）：返回 (词, 词首偏移)。
pub fn word_at_caret(source : String, caret : Int32) -> (String, Int32) {
  let chars = source.to_array()
  let pos = caret.clamp(min=0, max=chars.length())
  let mut start = pos
  while start > 0 && is_code_word_char(chars[start - 1]) {
    start = start - 1
  }
  let mut end = pos
  while end < chars.length() && is_code_word_char(chars[end]) {
    end = end + 1
  }
  (String::from_array(chars[start:end]), start)
}

///|
/// 补全候选：当前语言关键字 + 内建显示名 + 草稿里声明过的变量/控件名，
/// 按光标词前缀过滤（空词 = 全量，前 12 条）。
pub fn completions_for(
  language : @studio_lang.Language,
  controls : Array[@ir.Control],
  code_draft : String,
  prefix : String,
) -> Array[String] {
  let candidates : Array[String] = []
  let keywords = @studio_lang.keywords_for(language)
  for
    keyword in [
      keywords.declare_kw,
      keywords.if_kw,
      keywords.else_kw,
      keywords.else_if_kw,
      keywords.end_kw,
      keywords.count_kw,
      keywords.while_kw,
      keywords.break_kw,
      keywords.return_kw,
      keywords.true_kw,
      keywords.false_kw,
    ] {
    candidates.push(keyword)
  }
  for entry in @studio_lang.builtin_catalog() {
    candidates.push(
      match language {
        @studio_lang.ZhHans => entry.zh
        @studio_lang.En => entry.en
      },
    )
  }
  for control in controls {
    candidates.push(control.name)
  }
  // 草稿中的局部声明（变量 x / let x）
  for line_text in split_line_texts(code_draft) {
    let trimmed = line_text.trim().to_owned()
    let declare_kw_prefix = keywords.declare_kw + " "
    if trimmed.has_prefix(declare_kw_prefix) &&
      trimmed.length() > declare_kw_prefix.length() {
      let rest = trimmed[declare_kw_prefix.length():].to_owned()
      let mut name = rest
      if rest.rev_find(" ") is Some(index) {
        name = rest[:index].to_owned()
      } else if rest.rev_find("=") is Some(index) {
        name = rest[:index].to_owned()
      }
      let name = name.trim().to_owned()
      if name != "" && !candidates.contains(name) {
        candidates.push(name)
      }
    }
  }
  let filtered : Array[String] = []
  for candidate in candidates {
    if prefix == "" || candidate.has_prefix(prefix) {
      filtered.push(candidate)
    }
    if filtered.length() >= 12 {
      break
    }
  }
  filtered
}

///|
/// 补全候选 → 插入文本与光标位置：替换光标处的完整词。
pub fn apply_completion(
  source : String,
  caret : Int32,
  completion : String,
) -> (String, Int32) {
  let (word, start) = word_at_caret(source, caret)
  let text = source[:start].to_owned() +
    completion +
    source[start + word.length():].to_owned()
  (text, start + completion.length())
}

///|
/// 结构化补全项（H3）：label 展示、insert_text 插入、detail 说明列。
/// 内建命令/函数插入自带调用括号（`随机数()`），光标落进括号内；
/// 关键字与名字类候选原样插入。数据类型复用 richtext code_editor 的
/// `CodeCompletionItem`（widget 层的同款词汇，不再自造一份）。
pub fn completion_items_for(
  language : @studio_lang.Language,
  controls : Array[@ir.Control],
  code_draft : String,
  prefix : String,
) -> Array[@code_editor.CodeCompletionItem] {
  let candidates : Array[@code_editor.CodeCompletionItem] = []
  // 局部闭包不能带标签参数：insert 为空串 = 与 label 相同。
  let push_item = fn(label : String, insert : String, detail : String) -> Unit {
    candidates.push(
      @code_editor.CodeCompletionItem::new(
        label~,
        insert_text=if insert == "" { label } else { insert },
        detail~,
      ),
    )
  }
  let keywords = @studio_lang.keywords_for(language)
  for
    keyword in [
      keywords.declare_kw,
      keywords.if_kw,
      keywords.else_kw,
      keywords.else_if_kw,
      keywords.end_kw,
      keywords.count_kw,
      keywords.while_kw,
      keywords.break_kw,
      keywords.return_kw,
      keywords.true_kw,
      keywords.false_kw,
    ] {
    push_item(keyword, "", "")
  }
  for entry in @studio_lang.builtin_catalog() {
    let label = match language {
      @studio_lang.ZhHans => entry.zh
      @studio_lang.En => entry.en
    }
    let kind = match entry.kind {
      @studio_lang.Gate => "闸门"
      @studio_lang.Command => "命令"
      _ => "函数"
    }
    push_item(label, "\{label}()", kind)
  }
  for control in controls {
    push_item(control.name, "", "控件")
  }
  // 草稿中的局部声明（变量 x / let x）
  for line_text in split_line_texts(code_draft) {
    let trimmed = line_text.trim().to_owned()
    let declare_kw_prefix = keywords.declare_kw + " "
    if trimmed.has_prefix(declare_kw_prefix) &&
      trimmed.length() > declare_kw_prefix.length() {
      let rest = trimmed[declare_kw_prefix.length():].to_owned()
      let mut name = rest
      if rest.rev_find(" ") is Some(index) {
        name = rest[:index].to_owned()
      } else if rest.rev_find("=") is Some(index) {
        name = rest[:index].to_owned()
      }
      let name = name.trim().to_owned()
      let known = candidates.iter().any(item => item.label == name)
      if name != "" && !known {
        push_item(name, "", "变量")
      }
    }
  }
  let filtered : Array[@code_editor.CodeCompletionItem] = []
  for candidate in candidates {
    if prefix == "" || candidate.label.has_prefix(prefix) {
      filtered.push(candidate)
    }
    if filtered.length() >= 12 {
      break
    }
  }
  filtered
}

///|
/// 采纳一条补全：替换光标处的完整词为 insert_text；插入文本以 `()`
/// 结尾时光标落进括号内（下一个动作就是填参数）。
pub fn apply_completion_item(
  source : String,
  caret : Int32,
  item : @code_editor.CodeCompletionItem,
) -> (String, Int32) {
  let (text, end_caret) = apply_completion(source, caret, item.insert_text)
  let caret = if item.insert_text.has_suffix("()") {
    end_caret - 1
  } else {
    end_caret
  }
  (text, caret)
}

///|
/// 跳到声明：光标词在草稿中的首次声明行（`变量 词` / `let 词`），
/// 找不到声明行时找首次出现行。返回 1 起行号（0 = 无处可跳）。
pub fn declaration_line_of(
  language : @studio_lang.Language,
  code_draft : String,
  caret : Int32,
) -> Int32 {
  let (word, _) = word_at_caret(code_draft, caret)
  if word == "" {
    return 0
  }
  let lines = split_line_texts(code_draft)
  let keywords = @studio_lang.keywords_for(language)
  let declare_kw_prefix = keywords.declare_kw + " "
  let declare_en = "let "
  let mut first_use = 0
  let mut line_number = 1
  for line_text in lines {
    if line_text.contains(word) {
      let trimmed = line_text.trim().to_owned()
      let is_declare = trimmed.has_prefix(declare_kw_prefix + word) ||
        trimmed.has_prefix(declare_en + word)
      if is_declare {
        return line_number
      }
      if first_use == 0 {
        first_use = line_number
      }
    }
    line_number = line_number + 1
  }
  first_use
}

///|
/// 括号/引号自动闭合与跳过（H4）：成熟编辑器的「隐形标配」。
///
/// - 开括号/引号（`(` `[` `"`）且无选区：成对插入，光标落中间；
/// - 有选区：整段包裹（VS Code 的 wrap 口径），光标停闭括号前；
/// - 闭括号/引号且下一个字符就是它：跳过（不重复插入）——自动闭合后
///   用户手动敲闭括号，净效果是「跨过去」；
/// - 其余字符不产生变换（返回 None，走原始插入）。
///
/// 返回 (新文本, 新光标, 新选区)；选区语义交给 widget 的
/// `RichTextInputTransform`（None = 无选区）。
pub fn code_autoclose_transform(
  source : String,
  caret : Int32,
  selection : @core.TextRange?,
  inserted : String,
) -> (String, Int32, @core.TextRange?)? {
  let chars = source.to_array()
  let pos = caret.clamp(min=0, max=chars.length())
  let next_is = fn(c : Char) { pos < chars.length() && chars[pos] == c }
  let pair_of = fn(open : String) -> String {
    match open {
      "(" => ")"
      "[" => "]"
      _ => "\""
    }
  }
  if inserted == ")" || inserted == "]" {
    // 跳过：下一个字符就是同一个闭括号
    if (inserted == ")" && next_is(')')) || (inserted == "]" && next_is(']')) {
      return Some((source, pos + 1, None))
    }
    return None
  }
  if inserted == "\"" && next_is('"') {
    // 引号跳过（自动闭合后敲第二个引号 = 跨出去）
    return Some((source, pos + 1, None))
  }
  if inserted != "(" && inserted != "[" && inserted != "\"" {
    return None
  }
  let close = pair_of(inserted)
  match selection {
    Some(range) =>
      if range.end > range.start &&
        range.start >= 0 &&
        range.end <= chars.length() {
        // 包裹选区：open + selected + close，光标停在 close 之前
        let buf = StringBuilder()
        for c in chars[0:range.start] {
          buf.write_char(c)
        }
        buf.write_string(inserted)
        for c in chars[range.start:range.end] {
          buf.write_char(c)
        }
        buf.write_string(close)
        for c in chars[range.end:chars.length()] {
          buf.write_char(c)
        }
        Some((buf.to_string(), range.end + inserted.length(), None))
      } else {
        None
      }
    None => {
      let buf = StringBuilder()
      for c in chars[0:pos] {
        buf.write_char(c)
      }
      buf.write_string(inserted)
      buf.write_string(close)
      for c in chars[pos:chars.length()] {
        buf.write_char(c)
      }
      Some((buf.to_string(), pos + 1, None))
    }
  }
}

///|
/// 行注释切换（⌘/，H4）：选区跨多行时对**整组行**切换（VS Code 口径：
/// 组内只要还有未注释的行就整体加注释，否则整体去除）。
///
/// 返回 (新文本, 新光标, 新选区)：选区重钉到受影响行组的完整行区间
/// （列宽变化后选区跟着行走，光标取组尾）。
pub fn toggle_line_comment(
  source : String,
  caret : Int32,
  selection : @core.TextRange?,
) -> (String, Int32, @core.TextRange?) {
  let lines = split_line_texts(source)
  // 行偏移表：每行在源码里的起点
  let starts : Array[Int32] = []
  let mut offset = 0
  for line_text in lines {
    starts.push(offset)
    offset = offset + line_text.length() + 1
  }
  let total_lines = lines.length()
  // 受影响行组：选区跨到的所有行；无选区 = 光标所在行
  let (first, last) = match selection {
    Some(range) if range.end > range.start => {
      let f = @code_editor.code_editor_caret_position(source, range.start).line
      let l = @code_editor.code_editor_caret_position(
          source,
          (range.end - 1).max(0),
        ).line
      (f.clamp(min=1, max=total_lines), l.clamp(min=1, max=total_lines))
    }
    _ => {
      let c = @code_editor.code_editor_caret_position(source, caret).line
      (c.clamp(min=1, max=total_lines), c.clamp(min=1, max=total_lines))
    }
  }
  // 组内是否还有未注释行（缩进后 // 开头算已注释）
  let mut all_commented = true
  for line_number in first..<=last {
    let trimmed = lines[line_number - 1].trim().to_owned()
    if !trimmed.has_prefix("//") {
      all_commented = false
      break
    }
  }
  // 重建：逐行输出；受影响行按判定加/去注释
  let buf = StringBuilder()
  let mut new_caret = caret
  let mut new_start : Int32 = -1
  let mut new_end : Int32 = -1
  // `for i, x in array` 是 0 基；行的语义编号（first/last）是 1 基。
  for line_index, line_text in lines {
    let line_number = line_index + 1
    let line_start = starts[line_index]
    let in_group = line_number >= first && line_number <= last
    if !in_group {
      if new_start >= 0 && new_end < 0 {
        new_end = line_start - 1
      }
      buf.write_string(line_text)
    } else {
      if new_start < 0 {
        new_start = line_start
      }
      let indent_len = {
        let mut n = 0
        for c in line_text {
          if c == ' ' || c == '\t' {
            n = n + 1
          } else {
            break
          }
        }
        n
      }
      let indent = line_text[:indent_len].to_owned()
      let body = line_text[indent_len:].to_owned()
      if all_commented {
        // 去注释：剥 `//` 与其后一个空格；光标按实际剥除长度左移
        let stripped = if body.has_prefix("// ") {
          body[3:].to_owned()
        } else if body.has_prefix("//") {
          body[2:].to_owned()
        } else {
          body
        }
        let removed = body.length() - stripped.length()
        if caret > line_start + indent_len {
          new_caret = new_caret - removed
        }
        buf.write_string(indent)
        buf.write_string(stripped)
      } else {
        // 加注释：缩进之后插 `// `
        if caret > line_start + indent_len {
          new_caret = new_caret + 3
        }
        buf.write_string(indent)
        buf.write_string("// ")
        buf.write_string(body)
      }
    }
    if line_number < total_lines {
      buf.write_char('\n')
    }
  }
  let text = buf.to_string()
  // 组尾是最后一行时收尾分支不会触发：选区终点 = 新文本末尾。
  if new_start >= 0 && new_end < 0 {
    new_end = text.length()
  }
  if new_end < 0 {
    new_end = new_caret
  }
  let selection = if new_start >= 0 {
    Some(@core.TextRange::new(start=new_start, end=new_end))
  } else {
    None
  }
  (text, new_caret.max(0), selection)
}
