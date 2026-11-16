///|
/// MoonBit 工程文件的**文件内**符号跳转助手（H9，对标 Winc 的无 LSP
/// go-to-def 口径）：不引入语言服务器进程，定义/引用全靠文本扫描。
///
/// 边界（诚实声明）：这是**文件内**跳转——跨文件的定义查找、override
/// 解析、trait 方法都不在范围内；UI 侧的滚动可见性依赖文件编辑器的
/// 受控滚动管线（既有债务），本包只保证扫描结果的正确性。

///|
/// 判定一行（去缩进后）是否是 `word` 的定义行。识别口径：
/// - `fn word(` / `pub fn word(` / `priv fn word(`（含泛型 `fn word<`）
/// - `struct word` / `type word` / `enum word` / `trait word`
/// - `let word ` / `const word =`
pub fn mbt_is_definition_line(line : String, word : String) -> Bool {
  if word == "" {
    return false
  }
  let trimmed = line.trim(chars=" \t").to_owned()
  // 剥可见性修饰
  let body = if trimmed.has_prefix("pub ") || trimmed.has_prefix("priv ") {
    trimmed[4:].trim(chars=" \t").to_owned()
  } else {
    trimmed
  }
  let has_prefix_word = fn(keyword : String, terminator : String) -> Bool {
    let head = keyword + " " + word
    if body.has_prefix(head) {
      let rest = body[head.length():].to_owned()
      return rest.has_prefix(terminator) || rest == ""
    }
    false
  }
  has_prefix_word("fn", "(") ||
  has_prefix_word("fn", "<") ||
  has_prefix_word("struct", "") ||
  has_prefix_word("type", "") ||
  has_prefix_word("enum", "") ||
  has_prefix_word("trait", "") ||
  has_prefix_word("let", " ") ||
  has_prefix_word("const", " ") ||
  body.has_prefix("const " + word + "=")
}

///|
/// `word` 的定义行号（1 基；找不到返回 0）。同文件多处定义取第一处
/// （MoonBit 文件内同名定义罕见，首处即声明处）。
pub fn mbt_definition_line(source : String, caret : Int32) -> Int32 {
  let (word, _) = word_at_caret(source, caret)
  if word == "" {
    return 0
  }
  let mut line_number = 1
  for view in source.split("\n") {
    if mbt_is_definition_line(view.to_owned(), word) {
      return line_number
    }
    line_number = line_number + 1
  }
  0
}

///|
/// `word` 的引用行号集合（1 基，升序；**排除**定义行；上限 `cap`）。
/// 整词匹配（与编辑器出现高亮同口径）。
pub fn mbt_reference_lines(
  source : String,
  caret : Int32,
  cap~ : Int32 = 50,
) -> Array[Int32] {
  let (word, _) = word_at_caret(source, caret)
  let lines : Array[Int32] = []
  if word == "" {
    return lines
  }
  let def_line = mbt_definition_line(source, caret)
  let mut line_number = 1
  for view in source.split("\n") {
    let text = view.to_owned()
    if line_number == def_line {
      line_number = line_number + 1
      continue
    }
    // 整词扫描
    let chars = text.to_array()
    let word_chars = word.to_array()
    let mut i = 0
    let mut hit = false
    while i + word_chars.length() <= chars.length() && !hit {
      let mut same = true
      for k in 0..<word_chars.length() {
        if chars[i + k] != word_chars[k] {
          same = false
          break
        }
      }
      if same {
        let left_ok = i == 0 || !is_code_word_char(chars[i - 1])
        let right_index = i + word_chars.length()
        let right_ok = right_index >= chars.length() ||
          !is_code_word_char(chars[right_index])
        if left_ok && right_ok {
          hit = true
        }
      }
      i = i + 1
    }
    if hit {
      lines.push(line_number)
      if lines.length() >= cap {
        break
      }
    }
    line_number = line_number + 1
  }
  lines
}
