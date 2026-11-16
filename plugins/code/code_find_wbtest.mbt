///|
/// 文件内查找的游标环绕：-1（未定位）起步、末尾回卷。
test "find cursor wraps" {
  // 无命中
  assert_eq(find_next_index(0, 3), -1)
  assert_eq(find_prev_index(0, 1), -1)
  // 未定位（-1）：下一个从 0 起，上一个从末尾起
  assert_eq(find_next_index(3, -1), 0)
  assert_eq(find_prev_index(3, -1), 2)
  // 中间步进 / 两端环绕
  assert_eq(find_next_index(3, 0), 1)
  assert_eq(find_next_index(3, 2), 0)
  assert_eq(find_prev_index(3, 2), 1)
  assert_eq(find_prev_index(3, 0), 2)
  assert_eq(find_prev_index(1, 0), 0)
}

///|
/// 区间替换：中段、越界钳制、非法区间原样返回。
test "replace_range splices and clamps" {
  assert_eq(replace_range("abcdef", 2, 4, "XY"), "abXYef")
  // 越界：end 夹到串长
  assert_eq(replace_range("abc", 1, 99, "Z"), "aZ")
  // 非法/空区间原样返回
  assert_eq(replace_range("abc", 2, 2, "Z"), "abc")
  assert_eq(replace_range("abc", 5, 2, "Z"), "abc")
  assert_eq(replace_range("abc", -4, 1, "Z"), "Zbc")
}

///|
/// ⌘F 选区种子：单行选区作查询，多行/无选区给空串。
test "find seed takes single-line selection only" {
  let source = "alpha\nbeta"
  assert_eq(
    find_seed_from_selection(source, Some({ start: 0, end: 5, })),
    "alpha",
  )
  // 跨行选区 → 空串
  assert_eq(find_seed_from_selection(source, Some({ start: 2, end: 8, })), "")
  // 越界选区 → 空串
  assert_eq(find_seed_from_selection(source, Some({ start: 0, end: 99, })), "")
  assert_eq(find_seed_from_selection(source, None), "")
}

///|
/// 滚动对齐：命中行推到 lead 之下，越界夹取，不出现负滚动。
test "find scroll aligns and clamps" {
  let line_height = 20.0
  // 第 1 行：lead 之上无空间 → 0
  assert_eq(find_scroll_y(1, line_height, 120.0, 600.0), 0.0)
  // 中部行：index*H - lead
  assert_eq(find_scroll_y(11, line_height, 120.0, 600.0), 80.0)
  // 末尾行：不超过 content - line_height
  assert_eq(find_scroll_y(100, line_height, 120.0, 600.0), 580.0)
  // 行号 0 / 负数按第 1 行
  assert_eq(find_scroll_y(0, line_height, 120.0, 600.0), 0.0)
}

///|
/// 括号/引号自动闭合（H4）：成对插入光标居中、选区包裹、闭括号跳过。
test "autoclose pairs wraps and skips" {
  // 成对插入：光标落在括号内
  guard autoclose_result("(x", 2, None, "(") is Some((text, caret, sel)) else {
    fail("expected pair insert")
  }
  assert_eq(text, "(x()")
  assert_eq(caret, 3)
  assert_false(sel is Some(_))
  // 引号同理
  guard autoclose_result("a", 1, None, "\"") is Some((t2, c2, _)) else {
    fail("expected quote pair")
  }
  assert_eq(t2, "a\"\"")
  assert_eq(c2, 2)
  // 闭括号跳过：下一个字符就是 `)` 时只跨过去
  guard autoclose_result("f(x)", 3, None, ")") is Some((t3, c3, _)) else {
    fail("expected skip")
  }
  assert_eq(t3, "f(x)")
  assert_eq(c3, 4)
  // 自动闭合后敲第二个引号 = 跨出去
  guard autoclose_result("a\"\"", 2, None, "\"") is Some((t4, c4, _)) else {
    fail("expected quote skip")
  }
  assert_eq(t4, "a\"\"")
  assert_eq(c4, 3)
  // 普通字符：无变换
  assert_false(autoclose_result("a", 1, None, "x") is Some(_))
}

///|
/// 选区包裹（H4）：`( ` 把选中段整段包起来，光标停闭括号前。
test "autoclose wraps selection" {
  let source = "显示文本"
  guard autoclose_result(source, 4, Some({ start: 0, end: 4, }), "(")
    is Some((text, caret, _)) else {
    fail("expected wrap")
  }
  assert_eq(text, "(显示文本)")
  assert_eq(caret, 5)
}

///|
/// 行注释切换（⌘/，H4）：加注释（保缩进）/ 去注释 / 多行成组。
test "line comment toggles with indent" {
  // 加注释：缩进之后插 `// `
  let (added, _, _) = toggle_line_comment("  设置文本", 5, None)
  assert_eq(added, "  // 设置文本")
  // 去注释：剥 `// `，光标跟着左移
  let (removed, caret, _) = toggle_line_comment("  // 设置文本", 8, None)
  assert_eq(removed, "  设置文本")
  assert_eq(caret, 5)
  // 多行成组：组内还有未注释行 → 整组加注释，选区重钉行区间
  let source = "a\nb\nc"
  let (grouped, _, selection) = toggle_line_comment(
    source,
    0,
    Some({ start: 0, end: 5, }),
  )
  assert_eq(grouped, "// a\n// b\n// c")
  guard selection is Some(range) else { fail("expected line selection") }
  assert_eq(range.start, 0)
  assert_eq(range.end, 14)
  // 再切一次 → 全部去注释
  let (restored, _, _) = toggle_line_comment(grouped, 0, selection)
  assert_eq(restored, source)
}

///|
fn autoclose_result(
  source : String,
  caret : Int32,
  selection : @core.TextRange?,
  inserted : String,
) -> (String, Int32, @core.TextRange?)? {
  code_autoclose_transform(source, caret, selection, inserted)
}

///|
/// 词出现高亮（H5）：整词匹配、含光标处、上限截断、非词光标为空。
test "word occurrence ranges match whole words" {
  let source = "main run main domain main_x main"
  // 光标在第一个 main 上：三处整词（main_x 不算）
  let ranges = word_occurrence_ranges(source, 1)
  assert_eq(ranges.length(), 3)
  assert_eq(ranges[0].start, 0)
  assert_eq(ranges[1].start, 9)
  assert_eq(ranges[2].start, 28)
  // 光标在括号上（不在词上）→ 空
  let parens = "main ( run ) main"
  assert_eq(word_occurrence_ranges(parens, 5).length(), 0)
  // 空串光标 → 空
  assert_eq(word_occurrence_ranges("", 0).length(), 0)
  // 上限截断
  let capped = word_occurrence_ranges("a a a a a", 0, cap=2)
  assert_eq(capped.length(), 2)
  // 中文字符也是词字符：整词语义一致
  let zh = word_occurrence_ranges("显示 显示 显示", 0)
  assert_eq(zh.length(), 3)
}

///|
/// .mbt 文件内跳转（H9）：定义识别（fn/struct/let + 可见性修饰）与
/// 引用行集合（排除定义行、整词）。
test "mbt jump finds definitions and references" {
  let source = "fn greet(name : String) -> String {\n  let msg = greet_inner(name)\n}\n\nstruct Point {\n  x : Int\n}\n\nfn main {\n  let greeting = greet(\"hi\")\n  ignore(greeting)\n}"
  // 光标在调用处的 greet 上 → 定义在第 1 行
  // 光标在定义行上 → 也是第 1 行
  assert_eq(mbt_definition_line(source, 4), 1)
  // 未知词（文件末尾无词）→ 0
  assert_eq(mbt_definition_line(source, source.length()), 0)
  // 引用行：`greet_inner`/`greeting` 不是整词命中——真正的引用只有
  // 最后一段的第 10 行（定义行被排除）
  let refs = mbt_reference_lines(source, 5)
  assert_eq(refs.length(), 1)
  assert_eq(refs[0], 10)
  // struct 定义：光标在 Point 使用处 → 定义在第 3 行
  let pt = "let a = Point::make()\n\nstruct Point {\n  x : Int\n}"
  assert_eq(mbt_definition_line(pt, 9), 3)
  // struct 光标在定义行上 → 本行
  assert_eq(mbt_definition_line(pt, 32), 3)
}
