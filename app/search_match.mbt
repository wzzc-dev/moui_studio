///|
/// 工作区搜索的匹配引擎（H6）：字面 + **受限正则子集** + 大小写/整词。
///
/// 正则子集（对标「搜索框里的正则」实际用到的 90% 场景）：
/// `.` 任意单字符、`x*` `x+` `x?`（x = 字面/`.`/字符类）、
/// `[abc]` `[a-z]` `[^a-z]` 字符类、`\` 转义、`^` 行首锚、`$` 行尾锚。
/// 回溯带步数预算（每行 1 万步），病态模式不会卡死搜索。
///
/// 纯函数，逐行调用（与 search_task 的逐行扫描同一粒度）。

///|
/// 搜索选项：大小写敏感 / 受限正则 / 整词。
pub(all) struct SearchOptions {
  match_case : Bool
  use_regex : Bool
  whole_word : Bool
}

///|
/// 单个匹配的区间（行内偏移，左闭右开）。
/// （类型别名不引入：直接用 (Int, Int) 二元组，调用方解构。）

///|
/// ASCII 小写化（搜索的大小写不敏感口径：CJK 等无大小写不受影响）。
fn search_char_lower(c : Char) -> Char {
  let code = c.to_int()
  if code >= 65 && code <= 90 {
    (code + 32).unsafe_to_char()
  } else {
    c
  }
}

///|
/// 正则模式原子（解析产物；量词只作用在单宽原子上——搜索场景够用，
/// 也让回溯实现保持小而可测）。
priv enum SearchAtom {
  SaLit(Char)
  /// 大小写不敏感字面：两边都小写后比较
  SaLitCI(Char)
  SaDot
  SaCls(Array[Char], Array[(Char, Char)], Bool)
  SaStar(SearchAtom)
  SaPlus(SearchAtom)
  SaQuest(SearchAtom)
}

///|
priv struct SearchProgram {
  atoms : Array[SearchAtom]
  anchored_start : Bool
  anchored_end : Bool
}

///|
/// 模式解析错误（给 UI 的即时反馈文案）。
pub fn validate_search_pattern(
  query : String,
  options : SearchOptions,
) -> String? {
  if options.use_regex {
    match parse_search_regex(query, options.match_case) {
      Ok(_) => None
      Err(message) => Some(message)
    }
  } else {
    None
  }
}

///|

///|
fn parse_search_regex(
  pattern : String,
  match_case : Bool,
) -> Result[SearchProgram, String] {
  let chars = pattern.to_array()
  let atoms : Array[SearchAtom] = []
  let mut i = 0
  let mut anchored_start = false
  let mut anchored_end = false
  // 每个分支**自管 i 的推进**（此前共享的 `i = i + 1` 会把字符类/转义
  // 的多字符消耗覆盖掉——实测 `[a-c][0-9]` 解析成 Cls+字面'0'）。
  while i < chars.length() {
    let c = chars[i]
    if c == '^' && i == 0 {
      anchored_start = true
      i = i + 1
      continue
    }
    if c == '$' && i == chars.length() - 1 {
      anchored_end = true
      i = i + 1
      continue
    }
    let atom : SearchAtom = match c {
      '\\' => {
        if i + 1 >= chars.length() {
          return Err("正则错误：末尾的 \\ 缺少被转义字符")
        }
        let escaped = if match_case {
          SaLit(chars[i + 1])
        } else {
          SaLitCI(search_char_lower(chars[i + 1]))
        }
        i = i + 2
        escaped
      }
      '.' => {
        i = i + 1
        SaDot
      }
      '[' => {
        // 字符类：[^...] 否定；a-z 区间；] 首位为字面（宽松口径）
        let mut j = i + 1
        let mut negated = false
        if j < chars.length() && chars[j] == '^' {
          negated = true
          j = j + 1
        }
        let members : Array[Char] = []
        let ranges : Array[(Char, Char)] = []
        let mut first = true
        let mut closed = false
        while j < chars.length() {
          let mc = chars[j]
          if mc == ']' && !first {
            closed = true
            j = j + 1
            break
          }
          first = false
          if j + 2 < chars.length() &&
            chars[j + 1] == '-' &&
            chars[j + 2] != ']' {
            ranges.push((mc, chars[j + 2]))
            j = j + 3
          } else {
            members.push(mc)
            j = j + 1
          }
        }
        if !closed {
          return Err("正则错误：[ 缺少配对的 ]")
        }
        let members = if match_case {
          members
        } else {
          members.map(search_char_lower)
        }
        i = j
        SaCls(members, ranges, negated)
      }
      _ => {
        let literal = if match_case {
          SaLit(c)
        } else {
          SaLitCI(search_char_lower(c))
        }
        i = i + 1
        literal
      }
    }
    // 量词：作用于紧邻单字符原子（`ab*` = a + b*，搜索场景直觉口径）
    if i < chars.length() {
      let quantified : SearchAtom? = match chars[i] {
        '*' => Some(SaStar(atom))
        '+' => Some(SaPlus(atom))
        '?' => Some(SaQuest(atom))
        _ => None
      }
      match quantified {
        Some(quant) => {
          atoms.push(quant)
          i = i + 1
          continue
        }
        None => ()
      }
    }
    atoms.push(atom)
  }
  Ok({ atoms, anchored_start, anchored_end, })
}

///|
/// 单宽原子匹配一个字符，返回消耗后的位置（不匹配 None）。
fn search_atom_match1(
  atom : SearchAtom,
  text : Array[Char],
  si : Int32,
) -> Int32? {
  if si >= text.length() {
    return None
  }
  let c = text[si]
  match atom {
    SaLit(expected) => if c == expected { Some(si + 1) } else { None }
    SaLitCI(expected) =>
      if search_char_lower(c) == expected {
        Some(si + 1)
      } else {
        None
      }
    SaDot => if c != '\n' { Some(si + 1) } else { None }
    SaCls(members, ranges, negated) => {
      let mut hit = members.contains(c)
      if !hit {
        for range in ranges {
          let (lo, hi) = range
          if c >= lo && c <= hi {
            hit = true
            break
          }
        }
      }
      if hit != negated {
        Some(si + 1)
      } else {
        None
      }
    }
    // 量化原子在这里不该出现（解析时已展开为 SaStar 等容器）
    SaStar(_) | SaPlus(_) | SaQuest(_) => None
  }
}

///|
/// 从 si 起收集 `a*`/`a+` 可达的全部位置（递增、含 si）。
fn search_star_ends(
  atom : SearchAtom,
  text : Array[Char],
  si : Int32,
  budget : Ref[Int32],
) -> Array[Int32] {
  let ends = [si]
  let mut cur = si
  while budget.val > 0 {
    budget.val = budget.val - 1
    match search_atom_match1(atom, text, cur) {
      Some(next) => {
        if next == cur {
          break
        }
        cur = next
        ends.push(cur)
      }
      None => break
    }
  }
  ends
}

///|
/// 递归匹配原子序列，返回匹配终点；`budget` 防病态回溯。
fn search_match_seq(
  atoms : Array[SearchAtom],
  ai : Int32,
  text : Array[Char],
  si : Int32,
  budget : Ref[Int32],
) -> Int32? {
  if budget.val <= 0 {
    return None
  }
  budget.val = budget.val - 1
  if ai >= atoms.length() {
    return Some(si)
  }
  match atoms[ai] {
    SaStar(base) => {
      let ends = search_star_ends(base, text, si, budget)
      let mut k = ends.length() - 1
      while k >= 0 {
        match search_match_seq(atoms, ai + 1, text, ends[k], budget) {
          Some(end) => return Some(end)
          None => ()
        }
        k = k - 1
      }
      None
    }
    SaPlus(base) =>
      match search_atom_match1(base, text, si) {
        Some(first) =>
          match
            search_match_seq(
              [SaStar(base)] + atoms[ai + 1:].to_owned(),
              0,
              text,
              first,
              budget,
            ) {
            Some(end) => Some(end)
            None => None
          }
        None => None
      }
    SaQuest(base) =>
      match search_atom_match1(base, text, si) {
        Some(next) =>
          match search_match_seq(atoms, ai + 1, text, next, budget) {
            Some(end) => Some(end)
            None => search_match_seq(atoms, ai + 1, text, si, budget)
          }
        None => search_match_seq(atoms, ai + 1, text, si, budget)
      }
    plain => {
      let next = search_atom_match1(plain, text, si)
      match next {
        Some(nxt) => search_match_seq(atoms, ai + 1, text, nxt, budget)
        None => None
      }
    }
  }
}

///|
/// 一行内全部命中区间（升序、不重叠——每处命中后跳过其长度）。
pub fn search_line_spans(
  line : String,
  query : String,
  options : SearchOptions,
) -> Array[(Int32, Int32)] {
  let spans : Array[(Int32, Int32)] = []
  if query == "" {
    return spans
  }
  if !options.use_regex {
    let (hay, needle) = if options.match_case {
      (line, query)
    } else {
      (line.to_lower(), query.to_lower())
    }
    let hay_chars = hay.to_array()
    let needle_chars = needle.to_array()
    let mut i = 0
    while i + needle_chars.length() <= hay_chars.length() {
      let mut hit = true
      for k in 0..<needle_chars.length() {
        if hay_chars[i + k] != needle_chars[k] {
          hit = false
          break
        }
      }
      if hit {
        if !options.whole_word ||
          search_word_ok(hay_chars, i, needle_chars.length()) {
          spans.push((i, i + needle_chars.length()))
          i = i + needle_chars.length()
        } else {
          i = i + 1
        }
      } else {
        i = i + 1
      }
    }
    return spans
  }
  // 正则路径
  let program = match parse_search_regex(query, options.match_case) {
    Ok(value) => value
    Err(_) => return spans
  }
  let text_chars = (if options.match_case { line } else { line.to_lower() }).to_array()
  let budget : Ref[Int32] = Ref(10000)
  let mut start = 0
  while start <= text_chars.length() {
    if options.whole_word && !search_word_ok(text_chars, start, 0) {
      start = start + 1
      continue
    }
    let offset = if program.anchored_start { -1 } else { 0 }
    ignore(offset)
    if program.anchored_start && start != 0 {
      break
    }
    budget.val = 10000
    let end = match
      search_match_seq(program.atoms, 0, text_chars, start, budget) {
      Some(value) => value
      None => {
        start = start + 1
        continue
      }
    }
    if end == start {
      // 零宽命中（如 `a*`）无消费意义：跳过
      start = start + 1
      continue
    }
    if options.whole_word && !search_word_ok(text_chars, start, end - start) {
      start = start + 1
      continue
    }
    spans.push((start, end))
    start = if end > start { end } else { end + 1 }
  }
  if program.anchored_end {
    // 只保留贴行尾的命中
    let tail : Array[(Int32, Int32)] = []
    for span in spans {
      if span.1 == text_chars.length() {
        tail.push(span)
      }
    }
    return tail
  }
  spans
}

///|
/// 整词边界判定：span 两侧要么是边界、要么是非词字符。
/// `width` 为 0 时（正则路径先判起点）只查左边界。
fn search_word_ok(chars : Array[Char], start : Int32, width : Int32) -> Bool {
  let left_ok = start == 0 || !@code.is_code_word_char(chars[start - 1])
  let right_index = start + width
  let right_ok = right_index >= chars.length() ||
    !@code.is_code_word_char(chars[right_index])
  left_ok && right_ok
}

///|
/// 整行替换：全部命中按**从右往左**替换（偏移不失效）。
pub fn search_replace_line(
  line : String,
  query : String,
  replacement : String,
  options : SearchOptions,
) -> String {
  let spans = search_line_spans(line, query, options)
  if spans.length() == 0 {
    return line
  }
  let chars = line.to_array()
  let buf = StringBuilder()
  let mut written = 0
  for span in spans {
    let (start, end) = span
    while written < start {
      buf.write_char(chars[written])
      written = written + 1
    }
    buf.write_string(replacement)
    written = end
  }
  while written < chars.length() {
    buf.write_char(chars[written])
    written = written + 1
  }
  buf.to_string()
}

///|
/// 一行文本按查询替换后的**预览**（用于命中列表的 old → new 展示）：
/// 无替换草稿或无命中时返回 None。
pub fn search_line_preview(
  line : String,
  query : String,
  replacement : String,
  options : SearchOptions,
) -> String? {
  if replacement == "" || query == "" {
    return None
  }
  let replaced = search_replace_line(line, query, replacement, options)
  if replaced == line {
    None
  } else {
    Some(replaced)
  }
}
