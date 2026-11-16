///|
/// 文件内查找/替换的纯几何/游标助手（H2）。
///
/// 匹配集本身由 `moui_richtext/code_editor` 的 `code_find_matches` /
/// `code_replace_all` 承担（大小写敏感、不可重叠、顺序递增）；本文件补齐
/// 壳层需要的最后几块：游标环绕、命中行的滚动对齐、区间替换、⌘F 的
/// 选区种子。全部纯函数，可直接单测。

///|
/// 下一个命中的下标（环绕）：无命中返回 -1；游标 -1（尚未定位）从 0 开始。
pub fn find_next_index(total : Int32, current : Int32) -> Int32 {
  if total <= 0 {
    return -1
  }
  if current < 0 || current + 1 >= total {
    return 0
  }
  current + 1
}

///|
/// 上一个命中的下标（环绕）：无命中返回 -1；游标 -1 从最后一个开始。
pub fn find_prev_index(total : Int32, current : Int32) -> Int32 {
  if total <= 0 {
    return -1
  }
  if current <= 0 {
    return total - 1
  }
  current - 1
}

///|
/// 命中所在 1 基行 → 滚动 y：让命中行出现在视口上沿之下 `lead` 处
/// （reveal-line 观感），越界夹取。`line` 从 1 计；0 或负数按第 1 行。
pub fn find_scroll_y(
  line : Int32,
  line_height : Double,
  lead : Double,
  content_height : Double,
) -> Double {
  let index = (line - 1).max(0).to_double()
  (index * line_height - lead)
  .max(0.0)
  .min((content_height - line_height).max(0.0))
}

///|
/// 区间替换：`[start, end)` 换成 `replacement`（越界钳制，区间非法时原样返回）。
pub fn replace_range(
  source : String,
  start : Int32,
  end : Int32,
  replacement : String,
) -> String {
  let chars = source.to_array()
  let lo = start.max(0).min(chars.length())
  let hi = end.max(lo).min(chars.length())
  if lo == hi {
    return source
  }
  let buf = StringBuilder()
  for c in chars[0:lo] {
    buf.write_char(c)
  }
  buf.write_string(replacement)
  for c in chars[hi:chars.length()] {
    buf.write_char(c)
  }
  buf.to_string()
}

///|
/// ⌘F 的查询种子：当前选区文本（只认单行选区——跨行文本作为查询没有
/// 意义）；无选区或多行选区返回空串。
pub fn find_seed_from_selection(
  source : String,
  selection : @core.TextRange?,
) -> String {
  match selection {
    None => ""
    Some(range) => {
      if range.end <= range.start || range.end > source.length() {
        return ""
      }
      let text = source[range.start:range.end].to_owned()
      if text.contains("\n") {
        ""
      } else {
        text
      }
    }
  }
}
