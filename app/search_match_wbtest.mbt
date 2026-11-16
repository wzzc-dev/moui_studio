///|
fn literal_opts() -> SearchOptions {
  { match_case: true, use_regex: false, whole_word: false, }
}

///|
test "literal search spans and case sensitivity" {
  let line = "Set set SET"
  // 大小写敏感：只命中 Set
  assert_eq(search_line_spans(line, "set", literal_opts()), [(4, 7)])
  // 大小写不敏感：三处
  let ci : SearchOptions = { ..literal_opts(), match_case: false, }
  assert_eq(search_line_spans(line, "set", ci).length(), 3)
}

///|
test "whole word filters partial matches" {
  let opts : SearchOptions = { ..literal_opts(), whole_word: true, }
  let line = "main domain main_x main"
  // 整词：main_x / domain 内的前缀不命中
  let spans = search_line_spans(line, "main", opts)
  assert_eq(spans.length(), 2)
  assert_eq(spans[0].0, 0)
  assert_eq(spans[1].0, 19)
}

///|
test "regex subset supports dot star class anchors" {
  let re : SearchOptions = { ..literal_opts(), use_regex: true, }
  // . 任意单字符
  assert_eq(search_line_spans("abc aec", "a.c", re), [(0, 3), (4, 7)])
  // x* 量词
  assert_eq(search_line_spans("abbc ac", "ab*c", re), [(0, 4), (5, 7)])
  // 字符类与区间
  assert_eq(search_line_spans("a1 b2 c3", "[a-c][0-9]", re).length(), 3)
  // ^ $ 锚
  assert_eq(search_line_spans("abc abd", "^abc", re), [(0, 3)])
  assert_eq(search_line_spans("xabc", "^abc", re).length(), 0)
  assert_eq(search_line_spans("abc", "bc$", re), [(1, 3)])
  // 转义
  assert_eq(search_line_spans("a.c abc", "a\\.c", re), [(0, 3)])
  // 非法模式：结尾裸反斜杠 / 未闭合字符类（validate 给文案）
  assert_true(validate_search_pattern("a\\", re) is Some(_))
  assert_true(validate_search_pattern("[abc", re) is Some(_))
}

///|
test "replace line replaces all spans" {
  assert_eq(search_replace_line("a b a", "a", "X", literal_opts()), "X b X")
  // 大小写不敏感替换
  let ci : SearchOptions = { ..literal_opts(), match_case: false, }
  assert_eq(
    search_replace_line("Set set", "set", "启用", ci),
    "启用 启用",
  )
  // 正则替换
  let re : SearchOptions = { ..literal_opts(), use_regex: true, }
  // `a.c` 的 . 只吃一个字符：abbbc 不命中，axc 命中
  assert_eq(search_replace_line("abbbc axc", "a.c", "Z", re), "abbbc Z")
  // 预览：无命中返回 None
  assert_true(search_line_preview("abc", "zz", "Z", literal_opts()) is None)
}
