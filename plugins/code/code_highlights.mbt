///|
/// 编辑器行内高亮（H5）：出现次数高亮的数据面与纯助手。
///
/// 「当前行整行高亮」走 richtext 块级 `background`（app 侧直接设），
/// 不需要数据结构；这里只产出**词出现区间**（光标词的整词匹配），
/// 供 run 管线逐 token 上底色。

///|
/// 出现次数高亮的总量上限：长文件里的常见词可能匹配成百上千处，
/// 全画会拖垮渲染——超限即截断（视觉上「高亮停了」远好于「编辑卡了」）。
pub const CODE_OCCURRENCE_CAP : Int32 = 200

///|
/// 光标词的**整词**出现区间（含光标处这一个），按出现顺序、至多 `cap` 个。
/// 光标不在词上（空格/括号/空串）返回空表。
///
/// 整词判定：命中两侧要么是串边界、要么是非词字符——`main` 不会命中
/// `domain` 里的 `main` 前缀。
pub fn word_occurrence_ranges(
  source : String,
  caret : Int32,
  cap~ : Int32 = CODE_OCCURRENCE_CAP,
) -> Array[@core.TextRange] {
  let (word, _) = word_at_caret(source, caret)
  let ranges : Array[@core.TextRange] = []
  if word == "" {
    return ranges
  }
  let chars = source.to_array()
  let word_chars = word.to_array()
  let len = chars.length()
  let wlen = word_chars.length()
  if wlen == 0 || wlen > len {
    return ranges
  }
  let word_at = fn(index : Int32) -> Bool {
    if index + wlen > len {
      return false
    }
    for k in 0..<wlen {
      if chars[index + k] != word_chars[k] {
        return false
      }
    }
    // 整词边界：左侧非词字符（或串首），右侧非词字符（或串尾）
    let left_ok = index == 0 || !is_code_word_char(chars[index - 1])
    let right_ok = index + wlen == len ||
      !is_code_word_char(chars[index + wlen])
    left_ok && right_ok
  }
  let mut index : Int32 = 0
  while index + wlen <= len && ranges.length() < cap {
    if word_at(index) {
      ranges.push(@core.TextRange::new(start=index, end=index + wlen))
      index = index + wlen
    } else {
      index = index + 1
    }
  }
  ranges
}

///|
/// 行内高亮的种类（run 底色的语义档）：
/// - `HkBracket` 括号对成员（accent，最亮的导航高亮）
/// - `HkOccurrence` 光标词出现（蓝底，次亮）
/// 诊断红底不在此列——它直接压在两者之上（错误必须最显眼）。
pub(all) enum CodeHighlightKind {
  HkBracket
  HkOccurrence
}

///|
/// 一个行内高亮区间（源码偏移；run 管线按相交上底色）。
pub(all) struct CodeEditorHighlight {
  start : Int32
  end : Int32
  kind : CodeHighlightKind
}
