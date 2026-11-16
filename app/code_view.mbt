///|
/// v4 IDE 代码工作区：行号槽 + 真编辑面 + IR 行尺 + 脚注，
/// 以及空舞台。
///
/// 从 `workspace.mbt` 拆出（原文件 1162 行，逼近 1200 硬上限）。分工：
/// `workspace.mbt` 管窗格外壳与宽度分配（窗格头、分隔条、可视化工作区），
/// 本文件管**代码视图与空舞台**这两块内容渲染。
///
/// IR 是唯一事实来源——高亮与编辑都发生在 `model.code_draft`（IR 的
/// 渲染投影）上，提交时经 `parse_handler_body` 写回 IR，不产生第二份结构。
/// 编辑面是 `moui_richtext` 的受控富文本编辑器（光标/选区/撤销/剪贴板
/// 全部框架侧），DSL 着色通过 `format=` 的 token run 注入。

// ============================================================================
// 代码工作区
// ============================================================================

///|
/// 代码工作区：行号槽 + 受控编辑面 + IR 行尺 + 脚注。
/// 三列共用一份滚动状态（`model.code_ui.scroll`）：编辑面是滚动的事实来源，
/// 行号槽与竖尺是跟随者，行号 ↔ 色块的对应才不会错位。
///
/// 工程文件不再走这里：M3 起文件编辑面由统一 `editor_area` 的
/// `file.markdown` / `file.text` provider 承载。
pub fn code_workspace(
  model : Model,
  t : @i18n.Translator,
  width : Double,
  height : Double,
) -> @moui.View[Msg] {
  // 标题副行取当前子程序的控件名（match 作实参时逗号会被当成臂分隔，
  // 先落成局部量）。
  let handler_subtitle = match current_handler(model) {
    None => text(t, "app.handler.none")
    Some(handler) => handler.control_name
  }
  // 外观胶囊（M5-5e）：MoonBit（默认显示）⇄ DSL，点按循环。
  let head = pane_head(text(t, "app.pane.code"), handler_subtitle, width, [])
  let spans = ir_line_spans(model)
  // 高度预算：头 30 + 说明条 30 + 脚注 36 + 补全占位 1 + **底栏页签带 26**
  //（中心列的下缘与收起底栏的页签头相接——实测这 26pt 会被底栏盖住，
  // 脚注整行「消失」，切换芯片也随之不可见）,错误条可见时再 +24,
  // 查找条可见时再 +（34 + 替换行 34）。
  let error_reserve = if model.code_error == "" { 0.0 } else { 24.0 }
  let replace_row_h = if model.code_ui.find_replace_open { 34.0 } else { 0.0 }
  let find_reserve = if model.code_ui.find_open {
    34.0 + replace_row_h
  } else {
    0.0
  }
  let chrome = 123.0 + error_reserve + find_reserve
  let code_height = (height - chrome).max(120.0)
  let editor_width = (width - 2.0 - CODE_GUTTER_WIDTH - IR_RAIL_WIDTH).max(80.0)
  @views.container(
    @views.column(
      [
        head,
        code_error_bar(model, t, width),
        find_bar(model, t, width),
        // 行号槽 | 编辑面 | IR 竖尺 并排：三者同高，滚动同步由
        // `EditorScrolled` 单向汇聚到 model 再各自回填 offset。
        @views.row(
          [
            code_gutter(model, CODE_GUTTER_WIDTH, code_height),
            code_editor_surface(model, t, editor_width, code_height),
            ir_ruler(model, spans, code_height),
          ],
          spacing=0.0,
          align=Start,
        ).frame(width=width - 2.0, height=code_height),
        completion_popup(model, width),
        code_hint_bar(t, width),
        code_foot(model, t, width),
      ],
      spacing=0.0,
    ).frame(width~, height~),
    background=@chrome.ide_editor_background(),
    width~,
    height~,
    padding=0.0,
  )
}

///|
/// 行号槽宽度：4 位数行号 + 错误标记位（切片 B 启用）。
const CODE_GUTTER_WIDTH : Double = 44.0

///|
/// 语法错误条：`code_error` 非空时单行提示（提交失败时由 commit_code 写入）。
fn code_error_bar(
  model : Model,
  t : @i18n.Translator,
  width : Double,
) -> @moui.View[Msg] {
  if model.code_error == "" {
    @views.text("", width=1.0, height=1.0)
  } else {
    @views.container(
      @views.text(
        text(t, "app.code.error") + "：" + model.code_error,
        theme=@chrome.studio_theme(),
        width=(width - 20.0).max(80.0),
        height=20.0,
        align=TextStart,
      ).foreground(@chrome.ide_danger()),
      background=@chrome.ide_panel(),
      height=24.0,
      width=width - 2.0,
      padding=0.0,
    )
  }
}

///|
/// 行号槽：跟随编辑面滚动（共享 `code_scroll`），当前行点亮。
fn code_gutter(
  model : Model,
  width : Double,
  height : Double,
) -> @moui.View[Msg] {
  let active_line = @code_editor.code_editor_caret_position(
      model.code_draft,
      model.code_ui.caret,
    ).line
  let diagnostic_lines = @code_editor.code_editor_diagnostic_lines(
    model.code_draft,
    model.code_diagnostics,
  )
  let rows : Array[@moui.View[Msg]] = []
  for line in @code_editor.code_editor_source_lines(model.code_draft) {
    let is_active = line.number == active_line
    let has_diagnostic = diagnostic_lines.contains(line.number)
    let has_breakpoint = model.breakpoints.contains(line.number)
    // 行号槽 = 8pt 标记位 + 行号：诊断行画红点并把行号染红——
    // 「哪一行有问题」在滚动时也要一眼可辨。
    // 断点标记（G7.4）：实心圆点 = 已设断点;点击行号槽切换
    let marker = if has_breakpoint {
      @views.container(
        @views.center(
          @views.text("", width=1.0, height=1.0),
          width=6.0,
          height=6.0,
        ),
        background=@chrome.ide_danger(),
        corner_radius=3.0,
        width=6.0,
        height=6.0,
        padding=0.0,
      )
    } else {
      @views.container(
        @views.text("", width=1.0, height=1.0),
        background=if has_diagnostic {
          @chrome.ide_danger()
        } else {
          @chrome.ide_editor_background()
        },
        corner_radius=2.0,
        width=5.0,
        height=5.0,
        padding=0.0,
      )
    }
    rows.push(
      @views.container(
        @views.row(
          [
            @views.container(
              @views.center(marker, width=8.0, height=CODE_LINE_HEIGHT),
              width=8.0,
              height=CODE_LINE_HEIGHT,
              padding=0.0,
            ),
            @views.text(
              "\{line.number}",
              theme=@chrome.studio_theme(),
              role=Mono,
              width=(width - 16.0).max(20.0),
              height=CODE_LINE_HEIGHT,
              align=TextEnd,
            ).foreground(
              if has_diagnostic {
                @chrome.ide_danger()
              } else if is_active {
                @chrome.ide_text()
              } else {
                @chrome.ide_text_faint()
              },
            ),
          ],
          spacing=2.0,
          align=Center,
        ).frame(width~, height=CODE_LINE_HEIGHT),
        background=if is_active {
          @chrome.ide_panel_alt()
        } else {
          @chrome.ide_editor_background()
        },
        width~,
        height=CODE_LINE_HEIGHT,
        padding=0.0,
      ).on_tap(ToggleBreakpoint(line.number)),
    )
  }
  @views.scroll_view(
    @views.column(rows, spacing=0.0),
    offset=model.code_ui.scroll,
    width~,
    height~,
    on_scroll=Some(offset => CodeUiOp(@code.Scrolled(offset.y))),
    shows_indicator=false,
  )
}

///|
/// 代码行高：行号槽 / 编辑面块高 / IR 竖尺三方对齐的基准。
const CODE_LINE_HEIGHT : Double = 20.0

///|
/// 编辑面：`moui_richtext` 受控富文本编辑器。
/// DSL 着色走 `format=`（token run + source_range），换行自动缩进走
/// `input_transform=`，滚动上报走 `on_scroll=`（行号槽与竖尺跟随）。
fn code_editor_surface(
  model : Model,
  t : @i18n.Translator,
  width : Double,
  height : Double,
) -> @moui.View[Msg] {
  let font = @text.FontSpec::new(
    families=@text.FontFamilyStack::monospace(),
    size=13.0,
  )
  @moui_richtext.controlled_rich_text_editor(
    value=model.code_draft,
    on_input=source => EditCode(source),
    placeholder=text(t, "app.code.cheatsheet"),
    size=@geometry.Size::new(width~, height~),
    format=source => code_document(model, source, font),
    font~,
    foreground=@chrome.code_plain_color(),
    placeholder_color=@chrome.ide_text_faint(),
    background=@graphics.Brush::solid(@chrome.ide_editor_background()),
    cursor_color=@chrome.ide_accent(),
    corner_radius=0.0,
    on_selection_change=Some((caret, selection) => {
      CodeUiOp(@code.CaretMoved(caret, selection))
    }),
    input_transform=Some((source, caret, selection, inserted) => {
      if inserted == "\n" {
        code_newline_transform(model, source, caret)
      } else {
        // 括号/引号自动闭合、选区包裹、闭括号跳过（H4）
        match
          @code.code_autoclose_transform(source, caret, selection, inserted) {
          Some((text, next_caret, next_selection)) =>
            Some(
              @moui_richtext.RichTextInputTransform::new(
                text~,
                caret=next_caret,
                selection=next_selection,
              ),
            )
          None => None
        }
      }
    }),
    accepts_tab_input=false,
    visible_scroll_y=model.code_ui.scroll.y,
    on_scroll=Some(y => CodeUiOp(@code.Scrolled(y))),
    visible_viewport_height=height,
    visible_overscan=160.0,
    selection_caret=model.code_ui.caret,
    selection_range=model.code_ui.selection,
    kind="StudioCodeEditor",
    key=Some("studio-code-editor"),
  )
}

///|
/// DSL 源码 → 富文本文档：每行一个块，token run 带 `source_range` +
/// 语义配色。行高固定 `CODE_LINE_HEIGHT`，行号槽与竖尺才能逐行对齐。
fn code_document(
  model : Model,
  source : String,
  font : @text.FontSpec,
) -> @moui_richtext.RichTextDocument {
  let keywords = @studio_lang.keywords_for(model.language.dsl_language())
  let builtins = builtin_words(model.language.dsl_language())
  let diagnostics = model.code_diagnostics
  // 括号对高亮（H4）：光标处的括号与其配对括号（同色 accent 底）。
  // 词出现高亮（H5）：光标停在词上（且无选区）时，整词出现的所有位置。
  let caret = model.code_ui.caret
  let bracket_marks : Array[Int32] = match
    @code_editor.code_bracket_match(source, caret) {
    Some(matched) => [matched.open, matched.close]
    None => []
  }
  let occurrences : Array[@core.TextRange] = if model.code_ui.selection
    is Some(_) {
    []
  } else {
    @code.word_occurrence_ranges(source, caret)
  }
  let marks : Array[@code.CodeEditorHighlight] = []
  for offset in bracket_marks {
    marks.push({ start: offset, end: offset + 1, kind: HkBracket, })
  }
  for range in occurrences {
    marks.push({ start: range.start, end: range.end, kind: HkOccurrence, })
  }
  // 当前行整行高亮（H5）：caret 所在行（0 基行号 = caret 前的换行数）。
  let active_line : Int32 = {
    let mut count = 0
    for c in source[:caret.clamp(min=0, max=source.length())].to_owned() {
      if c == '\n' {
        count = count + 1
      }
    }
    count
  }
  let blocks : Array[@moui_richtext.RichTextBlock] = []
  let chars = source.to_array()
  let mut line_start = 0
  let mut index = 0
  let mut line_index = 0
  while index < chars.length() {
    if chars[index] == '\n' {
      blocks.push(
        code_line_block(
          String::from_array(chars[line_start:index]),
          line_start~,
          content_end=index,
          source_end=index + 1,
          keywords~,
          builtins~,
          diagnostics~,
          font~,
          marks~,
          active=line_index == active_line,
        ),
      )
      line_start = index + 1
      line_index = line_index + 1
    }
    index = index + 1
  }
  blocks.push(
    code_line_block(
      String::from_array(chars[line_start:chars.length()]),
      line_start~,
      content_end=chars.length(),
      source_end=chars.length(),
      keywords~,
      builtins~,
      diagnostics~,
      font~,
      marks~,
      active=line_index == active_line,
    ),
  )
  @moui_richtext.RichTextDocument::new(blocks~)
}

///|
/// 单行 → 富文本块：ranged token 直接映射 run（颜色取渲染层调色板）。
fn code_line_block(
  line : String,
  line_start~ : Int32,
  content_end~ : Int32,
  source_end~ : Int32,
  keywords~ : @studio_lang.Keywords,
  builtins~ : Array[String],
  diagnostics~ : Array[@code_editor.CodeDiagnostic],
  font~ : @text.FontSpec,
  moonbit~ : Bool = false,
  marks~ : Array[@code.CodeEditorHighlight] = [],
  active~ : Bool = false,
) -> @moui_richtext.RichTextBlock {
  let runs : Array[@moui_richtext.RichTextRun] = []
  let tokens : Array[RangedToken] = if moonbit {
    moonbit_line_ranged(line, line_start)
  } else {
    highlight_line_ranged(line, line_start, keywords, builtins)
  }
  for token in tokens {
    let start = token.start
    let end = start + token.text.length()
    // 行内标记：与诊断区间相交的 run 加淡红底——richtext 的装饰
    // 只有删除线，底色是「这一段有问题」的最低限度行内提示。
    let flagged = diagnostics
      .iter()
      .any(diagnostic => {
        diagnostic.range.start < end && start < diagnostic.range.end
      })
    // run 底色优先级：诊断红底 > 括号对 accent > 词出现蓝底
    //（错误必须压过导航性高亮）。
    let mut mark_tint : @graphics.Color? = None
    for mark in marks {
      if start < mark.end && mark.start < end {
        mark_tint = Some(
          match mark.kind {
            HkBracket => @chrome.ide_selection()
            HkOccurrence => @chrome.code_occurrence_tint()
          },
        )
        break
      }
    }
    runs.push(
      @moui_richtext.RichTextRun::new(
        text=token.text,
        font=Some(font),
        color=Some(code_token_color(token.kind)),
        background=if flagged {
          Some(@graphics.Brush::solid(@chrome.code_error_line_tint()))
        } else if mark_tint is Some(tint) {
          Some(@graphics.Brush::solid(tint))
        } else {
          None
        },
        source_range=Some({ start, end, }),
      ),
    )
  }
  // 缩进参考线（H5 v1）：首 token 若全为前导空白，按 2 列一个缩进单元
  // 切分、奇数单元上极淡底色——run 管线画不出竖线，块状明暗是当前
  // 架构下的近似（Tab 按 1 列计，宽度差异可接受）。
  if runs.length() > 0 {
    let first = runs[0]
    let text = first.text
    let mut all_ws = text.length() > 0
    for c in text {
      if c != ' ' && c != '\t' {
        all_ws = false
        break
      }
    }
    if all_ws && text.length() >= 2 {
      let guide_runs : Array[@moui_richtext.RichTextRun] = []
      let mut offset = 0
      let mut unit = 0
      while offset < text.length() {
        let end = (offset + 2).min(text.length())
        let piece = text[offset:end].to_owned()
        let piece_start = line_start + offset
        guide_runs.push(
          @moui_richtext.RichTextRun::new(
            text=piece,
            font=Some(font),
            color=Some(
              if tokens.length() > 0 {
                code_token_color(tokens[0].kind)
              } else {
                @chrome.code_plain_color()
              },
            ),
            background=if unit % 2 == 1 {
              Some(@graphics.Brush::solid(@chrome.code_indent_guide_tint()))
            } else {
              None
            },
            source_range=Some({
              start: piece_start,
              end: piece_start + piece.length(),
            }),
          ),
        )
        offset = end
        unit = unit + 1
      }
      runs[0] = guide_runs[0]
      for k in 1..<guide_runs.length() {
        runs.insert(k, guide_runs[k])
      }
    }
  }
  if runs.is_empty() {
    runs.push(
      @moui_richtext.RichTextRun::new(
        text="",
        font=Some(font),
        source_range=Some({ start: line_start, end: line_start, }),
      ),
    )
  }
  // 当前行整行高亮（H5）：块级背景（run 底色只盖到词面，块级才盖整行）。
  @moui_richtext.RichTextBlock::new(
    runs~,
    font=Some(font),
    background=if active {
      Some(@graphics.Brush::solid(@chrome.code_current_line_tint()))
    } else {
      None
    },
    source_range=Some({ start: line_start, end: source_end, }),
    content_range=Some({ start: line_start, end: content_end, }),
    line_height=Some(CODE_LINE_HEIGHT),
  )
}

///|
/// 换行输入变换：`\n` → `\n` + 缩进。缩进 = 当前行前导空白，
/// 当前行以块首关键字（如果/计次循环/当…）开头时多进一层；
/// 块尾关键字（结束/跳出循环）回退一层。分类器复用 DSL 解析器的
/// 关键字表，双语同一条路径。
fn code_newline_transform(
  model : Model,
  source : String,
  caret : Int32,
) -> @moui_richtext.RichTextInputTransform? {
  let indent = @code.dsl_indent_for_newline(
    model.language.dsl_language(),
    source,
    caret,
  )
  let (text, cursors) = @code_editor.code_insert_text(
    source,
    [@code_editor.CodeCursor::new(position=caret)],
    "\n" + indent,
  )
  let next_caret = match cursors {
    [cursor, ..] => cursor.position
    [] => caret
  }
  Some(
    @moui_richtext.RichTextInputTransform::new(
      text~,
      caret=next_caret,
      selection=None,
    ),
  )
}

///|
/// token 配色：模型只带语义分类，取色在渲染层。
fn code_token_color(kind : CodeTokenKind) -> @graphics.Color {
  match kind {
    TokKeyword => @chrome.code_keyword_color()
    TokString => @chrome.code_string_color()
    TokNumber => @chrome.code_number_color()
    TokBuiltin => @chrome.code_function_color()
    TokComment => @chrome.code_comment_color()
    TokPlain => @chrome.code_plain_color()
  }
}

///|
/// IR 映射竖条（设计稿 `#irRuler`）：30pt 宽的竖条，与右侧代码**逐行对齐**，
/// 每条语句按其行号区间画成一个色块。
///
/// 实现方式：**逐行一个 20pt 单元**的列，而不是一块 canvas。原因是交互：
/// canvas 是纯绘制节点，拿不到「悬停/点击了哪一条」；要按指针 y 反查就得
/// 自己在 `on_tap_with_frame` 里算，而 `on_hover` 只给 Bool、拿不到位置，
/// 悬停方向就永远做不出来。逐行单元让每行各自持有 `on_hover`/`on_tap`，
/// 命中判断交给框架，同时**对齐是天然的**（两列同为 20pt 行高）。
///
/// 连续块的观感靠圆角区分：区间首行圆上角、末行圆下角、中间行不圆角，
/// 相邻行贴在一起就还原了设计稿里一根长条的样子。
///
/// 交互（这是本窗格脚注「悬停代码行或右缘色块试试」的兑现）：
/// 悬停 → `HoverIrPath`（瞬态预览，离开还原）；点击 → `HighlightIrPath`
/// （驻留高亮，再点一次取消）。
pub fn ir_ruler(
  model : Model,
  spans : Array[IrLineSpan],
  height : Double,
) -> @moui.View[Msg] {
  // 全部行都画（编辑面是滚动事实来源，竖尺作为跟随者滚动同步）。
  let line_count = @code.split_line_texts(model.code_draft).length().max(1)
  let highlight = model.ir_highlight
  let cells : Array[@moui.View[Msg]] = []
  for line in 1..<=line_count {
    let span = ir_span_for_line(spans, line)
    let cell = match span {
      None =>
        // 无映射的行：留空白单元占位，保证与代码行不错位
        @views.container(
          @views.text("", width=1.0, height=1.0),
          background=@chrome.ide_panel(),
          width=IR_RAIL_WIDTH,
          height=IR_RAIL_LINE_HEIGHT,
          padding=0.0,
        )
      Some(span) => {
        let hovered_bar = match model.hover_path {
          Some(hover) => @blk.blocks_same_path(span.path, hover)
          None => false
        }
        // 驻留高亮（点击）与悬停（瞬态预览）是**不同**的视觉：
        // 驻留全亮暖黄，悬停半透明——竖尺是映射交互的唯一载体，
        // 两者同色就分不清「我看的是它」和「我选了它」。
        let pinned = @blk.blocks_same_path(span.path, highlight)
        let is_first = line == span.first_line
        let is_last = line == span.last_line
        // 首/末行圆角，中间行方角 —— 相邻贴合成一根长条
        let radius = if is_first && is_last {
          3.0
        } else if is_first {
          3.0
        } else if is_last {
          3.0
        } else {
          0.0
        }
        // 中间行向上/下各溢出 1pt，盖住单元间隙，避免长条出现横向接缝
        let bar_height = if is_first && is_last {
          14.0
        } else if is_first || is_last {
          17.0
        } else {
          IR_RAIL_LINE_HEIGHT
        }
        let bar = @views.container(
          @views.text("", width=1.0, height=1.0),
          background=if pinned {
            @chrome.ide_ir_highlight()
          } else if hovered_bar {
            @chrome.ide_ir_hover()
          } else {
            @chrome.block_category_fill(block_category(span.kind))
          },
          corner_radius=radius,
          width=14.0,
          height=bar_height,
          padding=0.0,
        )
        @views.container(
          @views.row(
            [
              @views.spacer(min_length=5.0, weight=0.0),
              bar,
              @views.spacer(min_length=0.0, weight=1.0),
            ],
            spacing=0.0,
            align=Center,
          ).frame(width=IR_RAIL_WIDTH, height=IR_RAIL_LINE_HEIGHT),
          background=@chrome.ide_panel(),
          width=IR_RAIL_WIDTH,
          height=IR_RAIL_LINE_HEIGHT,
          padding=0.0,
        )
        .on_hover(active => {
          HoverIrPath(if active { Some(span.path) } else { None })
        })
        .on_tap(HighlightIrPath(span.path))
      }
    }
    cells.push(cell)
  }
  // 竖尺是滚动的**跟随者**：offset 由编辑面（或竖尺自身）经
  // `EditorScrolled` 汇入 model，再回填到这里。
  @views.scroll_view(
    @views.column(cells, spacing=0.0),
    offset=model.code_ui.scroll,
    width=IR_RAIL_WIDTH,
    height~,
    on_scroll=Some(offset => CodeUiOp(@code.Scrolled(offset.y))),
    shows_indicator=false,
  )
}

///|
/// IR 竖条宽度（设计稿 #irRuler 30pt）。
pub const IR_RAIL_WIDTH : Double = 30.0

///|
/// 竖条行高：与代码行高一致，色块才能和行对齐。
const IR_RAIL_LINE_HEIGHT : Double = 20.0

///|
/// 代码脚注：光标行列读数 + 恢复渲染 + 编译轨入口。
/// 编辑已上移到主区（受控编辑面），脚注只留状态与动作。
fn code_foot(
  model : Model,
  t : @i18n.Translator,
  width : Double,
) -> @moui.View[Msg] {
  @views.container(
    @views.padding_xy(
      code_foot_row(model, t, (width - 16.0).max(120.0)),
      horizontal=8.0,
      vertical=6.0,
    ),
    background=@chrome.ide_panel(),
    width~,
    padding=0.0,
  )
}

///|
/// 代码视图的说明条（设计稿 `#codeFoot`）：一句话讲清「行号 ↔ 积木块」
/// 是双向的，并提示怎么试。它替代不了竖条本身，但用户第一次看到右侧
/// 色块时需要一个「那是什么」的答案。
fn code_hint_bar(t : @i18n.Translator, width : Double) -> @moui.View[Msg] {
  @views.container(
    @views.padding_xy(
      @chrome.fill_row(
        [
          @views.icon(Info, size=12.0, color=@chrome.ide_text_faint()),
          @views.text(
            @chrome.fit_label(
              text(t, "app.code.foot_hint"),
              (width - 44.0).max(80.0),
            ),
            theme=@chrome.studio_theme(),
            width=(width - 40.0).max(80.0),
            height=16.0,
            align=TextStart,
          ).foreground(@chrome.ide_text_faint()),
        ],
        (width - 20.0).max(80.0),
        8.0,
        Center,
      ),
      horizontal=10.0,
      vertical=0.0,
    ),
    background=@chrome.ide_panel(),
    height=30.0,
    width~,
    padding=0.0,
  )
}

///|
/// 代码页脚的动作行：光标行列 + 恢复 + 编译。宽度按可用宽分配，
/// 按钮用定宽胶囊（`@views.button` 的 width 是最小值，会把行撑破）。
fn code_foot_row(
  model : Model,
  t : @i18n.Translator,
  width : Double,
) -> @moui.View[Msg] {
  // 按钮宽**按标签实测宽**给（+左右各 10 内垫）：写死 62/68 会把
  // 「按 IR 重渲染」「编译 MoonBit」截成「按 IR 重渲」「编译 MoonB」。
  // 内垫取 34：`@chrome.text_estimate_width` 是估算，中文 + 拉丁混排的真实字形
  // 比估算宽 5-8px，取值要把这段差额也盖住（实测 26 仍差 2.7px）。
  let restore_w = @chrome.text_estimate_width(text(t, "app.code.restore")) +
    34.0
  let compile_w = @chrome.text_estimate_width(text(t, "app.code.compile")) +
    34.0
  let gap = 6.0
  let caret = @code_editor.code_editor_caret_position(
    model.code_draft,
    model.code_ui.caret,
  )
  let caret_label = text_with(t, "app.code.caret", [
    ("line", "\{caret.line}"),
    ("col", "\{caret.column}"),
  ])
  let appearance_w = match model.code_appearance {
    AppMoonBit => {
      let label = text(t, "app.code.switch_dsl")
      @chrome.text_estimate_width(label) * 1.05 + 28.0
    }
    AppDsl => {
      let label = text(t, "app.code.switch_moonbit")
      @chrome.text_estimate_width(label) * 1.05 + 28.0
    }
  }
  // 「按 IR 重渲染」只在 DSL 外观有意义（MoonBit 外观下恢复 = 原样重生成,
  // 点了没效果——实测反馈建议删除,收窄为按外观显隐）。
  let show_restore = model.code_appearance is AppDsl
  let restore_reserve = if show_restore { restore_w } else { 0.0 }
  let hint_w = (width - appearance_w - restore_reserve - compile_w - gap * 3.0).max(
    40.0,
  )
  // 外观切换芯片（实测反馈两轮：用户找不到入口）——脚注行右侧，
  // 文案写明**目标**（「切到中文 DSL」/「切到 MoonBit」），不存在歧义。
  let appearance_chip = match model.code_appearance {
    AppMoonBit => {
      let label = text(t, "app.code.switch_dsl")
      foot_chip(
        label,
        @chrome.text_estimate_width(label) * 1.05 + 28.0,
        false,
        SetCodeAppearance(AppDsl),
      )
    }
    AppDsl => {
      let label = text(t, "app.code.switch_moonbit")
      foot_chip(
        label,
        @chrome.text_estimate_width(label) * 1.05 + 28.0,
        false,
        SetCodeAppearance(AppMoonBit),
      )
    }
  }
  @chrome.fill_row(
    [
      @views.text(
        caret_label,
        theme=@chrome.studio_theme(),
        role=Mono,
        width=hint_w,
        height=16.0,
        align=TextStart,
      ).foreground(@chrome.ide_text_faint()),
      appearance_chip,
      if show_restore {
        foot_chip(
          text(t, "app.code.restore"),
          restore_w,
          false,
          RestoreCodeDraft,
        )
      } else {
        @views.text("", width=1.0, height=1.0)
      },
      foot_chip(text(t, "app.code.compile"), compile_w, true, CompileRun),
    ],
    width,
    gap,
    Center,
  )
}

///|
/// 页脚小胶囊：手搓定宽（button 的 width 是最小值，撑不出精确宽度）。
fn foot_chip(
  label : String,
  width : Double,
  primary : Bool,
  on_click : Msg,
) -> @moui.View[Msg] {
  @views.container(
    @views.center(
      // 文字宽 = 胶囊宽 − 左右内垫（各 4）。原来减 8 但内垫是 4+4，
      // 再叠上字形比估算宽，长标签会被截。
      @views.text(
        label,
        theme=@chrome.studio_theme(),
        width=(width - 6.0).max(20.0),
        height=16.0,
      ).foreground(
        if primary {
          @chrome.ide_accent()
        } else {
          @chrome.ide_text_muted()
        },
      ),
      width~,
      height=24.0,
    ),
    background=if primary {
      @chrome.ide_accent_soft()
    } else {
      @chrome.ide_panel_alt()
    },
    corner_radius=4.0,
    width~,
    height=24.0,
    padding=0.0,
  )
  .accessibility_label(label)
  .on_tap(on_click)
}

// ============================================================================
// 空舞台
// ============================================================================

///|
/// 空舞台：三工作区都收起时的引导面（设计稿 wsEmpty）。
/// 四个入口 = 起手式：新建空程序 / 载入样例 / 打开文件 / 生成提案。

///|
/// 空舞台的动作按钮：**按内容宽度**，不写死 150。
///
/// 写死 150 会让整行随按钮数量越出中心列：模板 3 颗 + 恢复入口最多 2 颗，
/// 5×150 + 4×10 = 790 > 1280 窗口下的中心列 724，最右那颗被面板裁掉
/// （实测 `+ 积木窗格` 只露出左半）。`@views.button` 的 `width` 又只是最小
/// 宽，所以宽度必须自己算准（`button_label_width`），并夹在窗格内。
const EMPTY_BUTTON_MIN_WIDTH : Double = 96.0

///|
/// 空舞台按钮行：一行放得下就一行，放不下就折成两行。
///
/// 折行而不是压缩：把 5 颗按钮压到 ~140 会让「新建问候程序」这种 6 字标签
/// 贴边（`@views.button` 内垫 32，6 全角字要 96+32=128）。两行更宽松，也
/// 不至于在窄窗口下把按钮挤出窗格。
fn empty_stage_button_rows(
  buttons : Array[@moui.View[Msg]],
  widths : Array[Double],
  width : Double,
) -> Array[@moui.View[Msg]] {
  let avail = (width - 24.0).max(120.0)
  let gap = 10.0
  let rows : Array[@moui.View[Msg]] = []
  let mut current : Array[@moui.View[Msg]] = []
  let mut used = 0.0
  let mut index = 0
  for button in buttons {
    let w = if index < widths.length() { widths[index] } else { 120.0 }
    let needed = if current.length() == 0 { w } else { used + gap + w }
    if current.length() > 0 && needed > avail {
      rows.push(@views.row(current, spacing=gap, align=Center))
      current = []
      used = 0.0
    }
    current.push(button)
    used = if used == 0.0 { w } else { used + gap + w }
    index = index + 1
  }
  if current.length() > 0 {
    rows.push(@views.row(current, spacing=gap, align=Center))
  }
  rows
}

///|
/// 空舞台：模板入口 + 窗格恢复入口。
pub fn empty_stage(
  model : Model,
  t : @i18n.Translator,
  width : Double,
  height : Double,
) -> @moui.View[Msg] {
  // 标签与其真实宽度成对收集，宽度供折行计算
  let specs : Array[(String, Msg, @style.ButtonVariant)] = [
    // 模板/空白都走「新建工程」：选本地文件夹落盘骨架（folder projects）
    (text(t, "app.empty.hello"), NewProjectRequested(0), Primary),
    (text(t, "app.empty.roll_call"), NewProjectRequested(1), Tonal),
    // 从真正的空白开始：选文件夹后从零写程序（配合语句插入面板）。
    (text(t, "app.empty.blank"), NewProjectRequested(-1), Tonal),
    (text(t, "app.empty.open"), OpenRequested, Outline),
  ]
  // 窗格都被关掉时，空舞台就是**唯一的恢复入口**（设计稿 `#btnAddLive` /
  // `#btnAddBlocks`）。只在真的有窗格被关掉时才加——否则「+ 实时应用」
  // 在一个已经显示着实时的界面上是个说不通的按钮。
  if !model.workbench.layout.pane_live {
    specs.push(
      (text(t, "app.pane.show_live"), WorkbenchOp(@wb.ShowPaneLive), Outline),
    )
  }
  if !blocks_pane_wanted(model) {
    specs.push(
      (
        text(t, "app.pane.show_blocks"),
        WorkbenchOp(@wb.ShowPaneBlocks),
        Outline,
      ),
    )
  }
  let buttons : Array[@moui.View[Msg]] = []
  let widths : Array[Double] = []
  for spec in specs {
    let (label, msg, variant) = spec
    let w = (button_label_width(label) + 16.0).max(EMPTY_BUTTON_MIN_WIDTH)
    widths.push(w)
    buttons.push(
      @views.button(label, on_click=msg, variant~, width=w, height=34.0),
    )
  }
  let button_rows = empty_stage_button_rows(buttons, widths, width)
  let words = @views.column(
    [
      @views.text(
        text(t, "app.empty.title"),
        theme=@chrome.studio_theme(),
        width=(@chrome.text_estimate_width(text(t, "app.empty.title")) * 1.02 +
        8.0).min(460.0),
        height=30.0,
      ).foreground(@chrome.ide_text()),
      // 长引导句按宽折行（英文版 766pt，460pt 单行必溢出）。
      @chrome.hint_lines_view(
        text(t, "app.empty.body"),
        460.0,
        @chrome.ide_text_faint(),
        2,
      ),
      @views.column(button_rows, spacing=8.0, align=Center),
    ],
    spacing=12.0,
    align=Center,
  )
  // 引导语**居中**：空舞台不再有「hero 输入框升到上方」这回事——AI 输入条
  // 已改由底栏页签/右栏停靠承载，不再浮在中心列上，所以引导语不需要让位。
  // （历史：hero 态曾把引导语用定长前导 spacer 顶到上沿，避免与浮起的
  // 输入卡撞在一起。输入卡离开中心列后这段分支失去意义。）
  @views.container(
    @views.center(words, width~, height~),
    background=@chrome.ide_editor_background(),
    width~,
    height~,
    padding=0.0,
  )
}

// ============================================================================
// 小工具
// ============================================================================

// 路径同一性/副本（S5i 去重）：same_path 与 plugins/blocks 的
// blocks_same_path 同构，壳统一改调 @blk.blocks_same_path；clone_path 无调用
// 点（死代码）已删除。

///|
/// 补全弹层（切片 H）：候选词胶囊行——点击插入并关闭。
/// 放在编辑面与说明条之间（不遮正文，不用弹层）。
fn completion_popup(model : Model, width : Double) -> @moui.View[Msg] {
  if !model.code_ui.completion_open {
    return @views.text("", width=1.0, height=1.0)
  }
  let chips : Array[@moui.View[Msg]] = []
  for index, item in model.code_ui.completions {
    let selected = index == model.code_ui.completion_selected
    let label_w = (@chrome.text_estimate_width(item.label) + 12.0).max(28.0)
    // 说明列（内建 kind / 控件 / 变量）：宽裕时才显示——窄栏优先保词面。
    let detail_w = if item.detail != "" && width > 460.0 {
      (@chrome.text_estimate_width(item.detail) + 8.0).max(28.0)
    } else {
      0.0
    }
    let chip_width = label_w + detail_w
    let label_cell = @views.container(
      @views.center(
        @views.text(
          item.label,
          theme=@chrome.studio_theme(),
          role=Mono,
          width=(label_w - 4.0).max(20.0),
          height=16.0,
        ).foreground(
          if selected {
            @chrome.ide_accent()
          } else {
            @chrome.ide_text()
          },
        ),
        width=label_w,
        height=20.0,
      ),
      background=if selected {
        @chrome.ide_selection()
      } else {
        @chrome.ide_accent_soft()
      },
      corner_radius=4.0,
      width=label_w,
      height=22.0,
      padding=0.0,
    )
    let cells : Array[@moui.View[Msg]] = if detail_w > 0.0 {
      [
        label_cell,
        @views.text(
          @chrome.fit_label(item.detail, detail_w),
          theme=@chrome.studio_theme(),
          role=Caption,
          width=detail_w,
          height=16.0,
          align=TextStart,
        ).foreground(@chrome.ide_text_faint()),
      ]
    } else {
      [label_cell]
    }
    chips.push(
      @views.container(
        @views.row(cells, spacing=4.0, align=Center).frame(
          width=chip_width,
          height=20.0,
        ),
        width=chip_width,
        height=22.0,
        padding=0.0,
      )
      .accessibility_label(item.label)
      .on_tap(CompletionAcceptLabel(item.label)),
    )
  }
  @views.container(
    @views.padding_xy(
      @views.scroll_view(
        @views.row(chips, spacing=4.0, align=Center),
        width=(width - 16.0).max(80.0),
        height=26.0,
        shows_indicator=false,
      ),
      horizontal=8.0,
      vertical=3.0,
    ),
    background=@chrome.ide_panel_alt(),
    width~,
    padding=0.0,
  )
}

///|
/// 编辑面 provider 的上下文：Studio 视图需要 `Model` 与翻译器。
priv struct StudioCtx {
  model : Model
  t : @i18n.Translator
}

///|
fn file_provider_view(
  model : Model,
  entry : @wb.DocumentEntry,
  host : @wb.EditorHost[Msg],
  width : Double,
  height : Double,
  markdown~ : Bool,
) -> @moui.View[Msg] {
  match entry.text_buffer() {
    Some(buffer) =>
      file_editor_frame(
        model,
        entry.doc,
        buffer,
        host,
        width,
        height,
        markdown~,
      )
    None =>
      @views.container(
        @views.empty(),
        background=@chrome.ide_editor_background(),
        width~,
        height~,
        padding=0.0,
      )
  }
}

///|
/// 文件编辑面外框：保存条 + 可滚动正文。文件名/脏点/关闭由全局 tab 承担，
/// 这里只留保存动作与正文。
fn file_editor_frame(
  model : Model,
  doc : @wb.Document,
  buffer : @wb.TextBuffer,
  host : @wb.EditorHost[Msg],
  width : Double,
  height : Double,
  markdown~ : Bool,
) -> @moui.View[Msg] {
  let t = translator(model)
  // **滚动方案(实测反馈:受控滚动不滚、无滚动条)**:受控编辑器的
  // visible_scroll_y 需要外部驱动,滚轮路径不可靠——改为**外层
  // scroll_view 承担滚动**(滚轮/滚动条都走它,与块画布同一机制),
  // 行号槽与编辑器放进同一行,一起滚;编辑器按**内容全高**渲染
  // (不传 viewport/overscan,不做窗口化)。
  let dirty = buffer.is_dirty()
  let viewport = (height - 26.0 - 8.0).max(120.0)
  let content_height = (buffer.draft.split("\n").count().to_double() *
  CODE_LINE_HEIGHT +
  60.0).max(viewport)
  let editor_width = (width - 48.0).max(80.0)
  // 错误概览标尺（H10）的诊断行：仅非 markdown 文本文件（编译报告按
  // 路径后缀对齐；脏草稿不标注——诚实优于误导）。
  let file_diag_lines = if markdown {
    []
  } else {
    file_diagnostic_lines(model, doc.resource, dirty)
  }
  // 编辑/预览双模式（H7）：仅 .md 文档提供；预览 = momark 阅读级渲染
  // （markdown_viewer），编辑态不变。
  let previewing = markdown && model.markdown_preview.contains(doc.resource)
  let body = if markdown {
    if previewing {
      markdown_preview_view(buffer.draft, editor_width, viewport)
    } else {
      markdown_file_body(buffer, host, editor_width, content_height)
    }
  } else {
    text_file_body(file_diag_lines, buffer, host, editor_width, content_height)
  }
  let body_height = if markdown {
    markdown_file_body_height(buffer~, editor_width, content_height)
  } else {
    content_height
  }
  let header = @views.container(
    @views.row(
      [
        @views.text(
          doc.resource + (if dirty { " ●" } else { "" }),
          theme=@chrome.studio_theme(),
          role=Mono,
          width=(width - 220.0).max(60.0),
          height=16.0,
          align=TextStart,
        ).foreground(@chrome.ide_text()),
        @views.spacer(min_length=6.0, weight=1.0),
        // 编辑/预览切换（H7）：仅 .md 文档出现——能力缺席不留空钮
        if markdown {
          @views.container(
            @views.center(
              @views.text(
                if previewing {
                  text(t, "app.md.edit")
                } else {
                  text(t, "app.md.preview")
                },
                theme=@chrome.studio_theme(),
                role=Caption,
                width=32.0,
                height=14.0,
              ).foreground(
                if previewing {
                  @chrome.ide_accent()
                } else {
                  @chrome.ide_text()
                },
              ),
              width=44.0,
              height=22.0,
            ),
            background=if previewing {
              @chrome.ide_selection()
            } else {
              @chrome.ide_panel_alt()
            },
            corner_radius=4.0,
            width=44.0,
            height=22.0,
            padding=0.0,
          ).on_tap(ToggleMarkdownPreview(doc.resource))
        } else {
          @views.empty()
        },
        foot_chip(
          text(t, "app.file.save"),
          @chrome.text_estimate_width(text(t, "app.file.save")) + 24.0,
          dirty && !previewing,
          host.save,
        ),
        foot_chip(
          text(t, "app.file.save.all"),
          @chrome.text_estimate_width(text(t, "app.file.save.all")) + 24.0,
          model.workbench.docs.any_file_dirty(),
          SaveAllFiles,
        ),
      ],
      spacing=6.0,
      align=Center,
    ),
    background=@chrome.ide_panel(),
    width~,
    height=26.0,
    padding=0.0,
  )
  // 错误概览标尺（H10）：全文件的诊断行**压缩**进固定窄列——不随内容
  // 滚动，长文件不滚动也能看到错误分布（gutter 红点随内容滚走就看不见）。
  // 仅非 markdown 文本文件（预览态没有「行」概念）。
  let overview = if markdown {
    @views.empty()
  } else {
    diagnostic_overview_ruler(
      file_diag_lines,
      buffer.draft.split("\n").count(),
      viewport,
    )
  }
  let scroll_body = @views.scroll_view(
    @views.row([body], spacing=0.0, align=Start).frame(
      width=(width - 30.0).max(80.0),
      height=body_height,
    ),
    width=(width - 8.0).max(80.0),
    height=viewport,
    shows_indicator=true,
  )
  @views.column(
    [
      header,
      @views.row([scroll_body, overview], spacing=2.0, align=Start).frame(
        width~,
        height=viewport,
      ),
    ],
    spacing=0.0,
  ).frame(width~, height~)
}

///|
/// 错误概览标尺（H10）：视口压缩成 4pt 槽位列，每个槽映射一段行区间，
/// 区间内有诊断行即红色——长文件不滚动也能看到错误的分布与密度。
fn diagnostic_overview_ruler(
  diagnostic_lines : Array[Int32],
  total_lines : Int32,
  height : Double,
) -> @moui.View[Msg] {
  let slot_h = 4.0
  let slot_count = (height / slot_h).max(1.0).min(200.0).to_int()
  let per = (total_lines.to_double() / slot_count.to_double()).max(1.0)
  let slots : Array[@moui.View[Msg]] = []
  for slot in 0..<slot_count {
    let lo = slot.to_double() * per + 1.0
    let hi = (slot + 1).to_double() * per
    let mut hit = false
    for line in diagnostic_lines {
      if line.to_double() >= lo && line.to_double() <= hi {
        hit = true
        break
      }
    }
    slots.push(
      @views.container(
        @views.text("", width=1.0, height=1.0),
        background=if hit {
          @chrome.ide_danger()
        } else {
          @chrome.ide_border_soft()
        },
        width=6.0,
        height=(slot_h - 1.0).max(2.0),
        padding=0.0,
      ),
    )
  }
  @views.container(
    @views.column(slots, spacing=0.0).frame(width=8.0, height~),
    background=@chrome.ide_panel(),
    width=8.0,
    height~,
    padding=0.0,
  )
}

///|
/// Markdown 编辑面：MoMark session（块级结构渲染 + 标记就地 reveal +
/// 真编辑事务）；无会话时退回一次性格式化渲染。
fn markdown_file_body(
  buffer : @wb.TextBuffer,
  host : @wb.EditorHost[Msg],
  editor_width : Double,
  content_height : Double,
) -> @moui.View[Msg] {
  match buffer.md_session {
    Some(session) =>
      @md.markdown_session_file_view(
        session~,
        selection=@moui_richtext.MarkdownEditorSelection::{
          caret: buffer.caret,
          selection: buffer.selection,
        },
        on_transaction=host.markdown,
        on_selection_change=host.caret,
        width=editor_width,
        height=content_height,
        font=@text.FontSpec::new(size=13.0),
        foreground=@chrome.ide_text(),
        placeholder_color=@chrome.ide_text_faint(),
        background=@graphics.Brush::solid(@chrome.ide_editor_background()),
        cursor_color=@chrome.ide_accent(),
      )
    None =>
      @md.markdown_file_view(
        content=buffer.draft,
        on_input=host.edit,
        width=editor_width,
        height=content_height,
        font=@text.FontSpec::new(size=13.0),
        foreground=@chrome.ide_text(),
        placeholder_color=@chrome.ide_text_faint(),
        background=@graphics.Brush::solid(@chrome.ide_editor_background()),
        cursor_color=@chrome.ide_accent(),
      )
  }
}

///|
/// 文本编辑面：行号槽 + mono 受控编辑器（MoonBit 词法着色）。
/// 行号槽带**真编译诊断标记**（P1-4 回填：编译报告按路径后缀对齐本文件）。
fn text_file_body(
  diagnostic_lines : Array[Int32],
  buffer : @wb.TextBuffer,
  host : @wb.EditorHost[Msg],
  editor_width : Double,
  content_height : Double,
) -> @moui.View[Msg] {
  @views.row(
    [
      project_file_gutter(buffer, diagnostic_lines),
      @moui_richtext.controlled_rich_text_editor(
        value=buffer.draft,
        on_input=host.edit,
        placeholder="",
        size=@geometry.Size::new(width=editor_width, height=content_height),
        // M6①：工程文件是用户手改的 MoonBit 源码——着色升级为
        // 内核 MoonBit 词法器（此前 plain：永不匹配的空关键字表）
        format=source => {
          plain_code_document(source, @code.mono_code_font(), moonbit=true)
        },
        font=@code.mono_code_font(),
        foreground=@chrome.ide_text(),
        placeholder_color=@chrome.ide_text_faint(),
        background=@graphics.Brush::solid(@chrome.ide_editor_background()),
        cursor_color=@chrome.ide_accent(),
        corner_radius=0.0,
        on_selection_change=Some(host.caret),
        selection_caret=buffer.caret,
        selection_range=buffer.selection,
        kind="StudioProjectFileEditor",
        key=Some("studio-project-file-editor"),
      ),
    ],
    spacing=0.0,
    align=Start,
  )
}

///|
/// Markdown 编辑面内容全高（scroll_view 外层滚动需要）：session 块级
/// 几何优先，无会话时退回一次性格式化估算。
fn markdown_file_body_height(
  buffer~ : @wb.TextBuffer,
  editor_width : Double,
  content_height : Double,
) -> Double {
  match buffer.md_session {
    Some(session) =>
      session
      .estimated_content_height(
        base=@text.FontSpec::new(size=13.0),
        content_width=editor_width,
      )
      .max(content_height)
    None =>
      @md.markdown_content_height(
        content=buffer.draft,
        width=editor_width,
        font=@text.FontSpec::new(size=13.0),
      ).max(content_height)
  }
}

///|
fn studio_editor_provider(
  id : String,
  accepts : (Model) -> Bool,
  render : (Model, @i18n.Translator, Double, Double) -> @moui.View[Msg],
) -> @wb.EditorProvider[StudioCtx, Msg] {
  {
    id,
    priority: 100,
    accepts: (ctx, doc) => doc.kind is @wb.StudioDoc && accepts(ctx.model),
    render: (ctx, _entry, _host, width, height) => {
      render(ctx.model, ctx.t, width, height)
    },
  }
}

///|
fn file_editor_provider(
  id : String,
  priority : Int32,
  accepts : (Model, @wb.Document) -> Bool,
  markdown~ : Bool,
) -> @wb.EditorProvider[StudioCtx, Msg] {
  {
    id,
    priority,
    accepts: (ctx, doc) => doc.kind is @wb.FileDoc && accepts(ctx.model, doc),
    render: (ctx, entry, host, width, height) => {
      file_provider_view(ctx.model, entry, host, width, height, markdown~)
    },
  }
}

///|
/// 透视 → 常驻 Studio 文档的偏好 provider。文件文档不受影响：
/// `resolve_provider` 找不到认领的 Studio provider 后，会按优先级回退到
/// `file.markdown` / `file.text`。
pub fn preferred_provider(model : Model) -> String {
  if model.perspective is PsDesign {
    "studio.design"
  } else if model.perspective is PsBlocks {
    "studio.blocks"
  } else {
    match model.workspace {
      WsPreview => "studio.preview"
      WsCode => "studio.code"
      _ => "studio.visual"
    }
  }
}

///|
/// 编译期注册的编辑面 provider（ADR 0038：静态组合，无动态加载）。
fn editor_providers() -> Array[@wb.EditorProvider[StudioCtx, Msg]] {
  [
    studio_editor_provider(
      "studio.visual",
      model => {
        !perspective_standalone(model) &&
        (model.workspace is WsVisual || model.workspace is WsEmpty)
      },
      (model, t, width, height) => {
        if model.workspace is WsEmpty {
          empty_stage(model, t, width, height)
        } else {
          visual_workspace(model, t, width, height)
        }
      },
    ),
    studio_editor_provider(
      "studio.code",
      model => !perspective_standalone(model) && model.workspace is WsCode,
      code_workspace,
    ),
    studio_editor_provider(
      "studio.preview",
      model => !perspective_standalone(model) && model.workspace is WsPreview,
      preview_workspace,
    ),
    studio_editor_provider(
      "studio.design",
      model => model.perspective is PsDesign,
      live_pane,
    ),
    studio_editor_provider(
      "studio.blocks",
      model => model.perspective is PsBlocks,
      blocks_pane,
    ),
    file_editor_provider(
      "file.markdown",
      20,
      (model, doc) => {
        doc.resource.has_suffix(".md") && plugin_active(model, "markdown")
      },
      markdown=true,
    ),
    file_editor_provider("file.text", 0, (_, _) => true, markdown=false),
  ]
}

///|
fn perspective_standalone(model : Model) -> Bool {
  model.perspective is PsDesign || model.perspective is PsBlocks
}

///|
/// 工程文件 → 富文本文档:**plain 口径**——不做 DSL 着色(工程文件是
/// 用户手改的 MoonBit 源码,不是 IR 投影),每行一个块、单一 mono run;
/// source/content 区间沿用 IR 编辑面的行块约定。
fn plain_code_document(
  source : String,
  font : @text.FontSpec,
  moonbit~ : Bool = false,
) -> @moui_richtext.RichTextDocument {
  // **与 IR 编辑面同一条文档管线**（实测光标/选区问题的收敛手段）：
  // 复用 code_line_block（分词/空行/区间约定完全一致）。默认关键字表与
  // 内建表给「永不匹配」的空值；moonbit=true 时改用内核 MoonBit 词法
  // 器（M6①：工程文件是用户手改的 MoonBit 源码）。
  let no_keywords = @studio_lang.Keywords::empty()
  let blocks : Array[@moui_richtext.RichTextBlock] = []
  let chars = source.to_array()
  let mut line_start = 0
  let mut index = 0
  while index < chars.length() {
    if chars[index] == '\n' {
      blocks.push(
        code_line_block(
          String::from_array(chars[line_start:index]),
          line_start~,
          content_end=index,
          source_end=index + 1,
          keywords=no_keywords,
          builtins=[],
          diagnostics=[],
          font~,
          moonbit~,
        ),
      )
      line_start = index + 1
    }
    index = index + 1
  }
  blocks.push(
    code_line_block(
      String::from_array(chars[line_start:chars.length()]),
      line_start~,
      content_end=chars.length(),
      source_end=chars.length(),
      keywords=no_keywords,
      builtins=[],
      diagnostics=[],
      font~,
      moonbit~,
    ),
  )
  @moui_richtext.RichTextDocument::new(blocks~)
}

///|
/// 工程文件编辑器的行号槽:与 IR 编辑面的 code_gutter 同构——
/// 行号列跟随编辑器滚动（共享 project_file_scroll）。诊断行：行号染红 +
/// 标记点（与 handler 编辑面同一视觉语言）。
fn project_file_gutter(
  buffer : @wb.TextBuffer,
  diagnostic_lines : Array[Int32],
) -> @moui.View[Msg] {
  let rows : Array[@moui.View[Msg]] = []
  let line_count = buffer.draft.split("\n").count()
  let mut number = 1
  while number <= line_count {
    let has_diagnostic = diagnostic_lines.contains(number)
    rows.push(
      @views.container(
        @views.row(
          [
            @views.container(
              @views.text("", width=1.0, height=1.0),
              background=if has_diagnostic {
                @chrome.ide_danger()
              } else {
                @chrome.ide_editor_background()
              },
              corner_radius=2.0,
              width=5.0,
              height=5.0,
              padding=0.0,
            ),
            @views.text(
              "\{number}",
              theme=@chrome.studio_theme(),
              role=Mono,
              width=36.0,
              height=CODE_LINE_HEIGHT,
              align=TextEnd,
            ).foreground(
              if has_diagnostic {
                @chrome.ide_danger()
              } else {
                @chrome.ide_text_faint()
              },
            ),
          ],
          spacing=3.0,
          align=Center,
        ).frame(width=44.0, height=CODE_LINE_HEIGHT),
        width=44.0,
        height=CODE_LINE_HEIGHT,
        padding=0.0,
      ),
    )
    number = number + 1
  }
  // 行号列与编辑器在同一外层 scroll_view 里（一起滚,无独立滚动状态）。
  @views.column(rows, spacing=0.0)
}

///|
/// 真编译诊断 → 当前工程文件的行号集合（P1-4 回填）：报告里的 file 可能
/// 是绝对路径，按路径后缀与文档资源对齐（双向后缀，兼容工作区相对/绝对）。
/// 草稿脏时不标注——诊断对应的是上一次编译的文本，脏了就可能错位，
/// 诚实优于误导；保存后（下一次编译前）沿用最近一次报告。
fn file_diagnostic_lines(
  model : Model,
  resource : String,
  dirty : Bool,
) -> Array[Int32] {
  if dirty {
    return []
  }
  let report = match model.compile_report {
    Some(value) => value
    None => return []
  }
  let lines : Array[Int32] = []
  for diagnostic in report.diagnostics {
    if diagnostic.line <= 0 {
      continue
    }
    let matches = diagnostic.file.has_suffix(resource) ||
      resource.has_suffix(diagnostic.file)
    if matches && !lines.contains(diagnostic.line) {
      lines.push(diagnostic.line)
    }
  }
  lines
}

///|
/// 文件内查找/替换条（H2）：查询行（输入 + 计数 + 上一个/下一个 +
/// 替换行开关 + 关闭）与可选的替换行（替换 / 全部替换）。
/// 插在错误条与编辑行之间（同 completion_popup 的「不遮正文」纪律）。
fn find_bar(
  model : Model,
  t : @i18n.Translator,
  width : Double,
) -> @moui.View[Msg] {
  if !model.code_ui.find_open {
    return @views.text("", width=1.0, height=1.0)
  }
  let matches = @code_editor.code_find_matches(
    model.code_draft,
    model.code_ui.find_query,
  )
  let total = matches.length()
  let count_text = if model.code_ui.find_query == "" {
    ""
  } else if total == 0 {
    text(t, "app.code.find.none")
  } else {
    "\{model.code_ui.find_current + 1}/\{total}"
  }
  let field_width = (width * 0.4).max(120.0)
  let chip = fn(
    label : String,
    enabled : Bool,
    on_click : Msg,
    width : Double,
  ) -> @moui.View[Msg] {
    @views.container(
      @views.center(
        @views.text(
          label,
          theme=@chrome.studio_theme(),
          role=Caption,
          width=(width - 8.0).max(16.0),
          height=14.0,
        ).foreground(
          if enabled {
            @chrome.ide_text()
          } else {
            @chrome.ide_text_faint()
          },
        ),
        width~,
        height=22.0,
      ),
      background=@chrome.ide_panel_alt(),
      corner_radius=4.0,
      width~,
      height=22.0,
      padding=0.0,
    ).on_tap(if enabled { on_click } else { Msg::Noop })
  }
  let close_button = @views.container(
      @views.center(
        @views.text(
          "✕",
          theme=@chrome.studio_theme(),
          role=Caption,
          width=12.0,
          height=14.0,
        ).foreground(@chrome.ide_text_muted()),
        width=22.0,
        height=22.0,
      ),
      background=@chrome.ide_panel_alt(),
      corner_radius=4.0,
      width=22.0,
      height=22.0,
      padding=0.0,
    )
    .accessibility_label(text(t, "app.code.find.close"))
    .on_tap(FindClose)
  let query_row = @chrome.fill_row(
    [
      @views.text_field(
        model.code_ui.find_query,
        on_input=query => FindQueryChanged(query),
        on_submit=Some(FindNext),
        placeholder=text(t, "app.code.find"),
        width=field_width,
        height=@chrome.FIELD_HEIGHT,
      ),
      @views.text(
        @chrome.fit_label(count_text, 72.0),
        theme=@chrome.studio_theme(),
        role=Caption,
        width=72.0,
        height=16.0,
        align=TextCenter,
      ).foreground(@chrome.ide_text_faint()),
      chip(
        text(t, "app.code.find.prev"),
        total > 0,
        FindPrev,
        @chrome.text_estimate_width(text(t, "app.code.find.prev")) + 20.0,
      ),
      chip(
        text(t, "app.code.find.next"),
        total > 0,
        FindNext,
        @chrome.text_estimate_width(text(t, "app.code.find.next")) + 20.0,
      ),
      chip(
        text(t, "app.code.replace"),
        model.code_ui.find_replace_open == false,
        FindToggleReplaceRow,
        @chrome.text_estimate_width(text(t, "app.code.replace")) + 20.0,
      ),
      @views.spacer(min_length=6.0, weight=1.0),
      close_button,
    ],
    (width - 16.0).max(160.0),
    6.0,
    Center,
  )
  let rows : Array[@moui.View[Msg]] = [
    @views.container(
      query_row,
      width=(width - 16.0).max(160.0),
      height=30.0,
      padding=0.0,
    ),
  ]
  if model.code_ui.find_replace_open {
    let replace_width = (width * 0.4).max(120.0)
    rows.push(
      @views.container(
        @chrome.fill_row(
          [
            @views.text_field(
              model.code_ui.find_replace,
              on_input=value => FindReplaceChanged(value),
              on_submit=Some(FindReplaceCurrent),
              placeholder=text(t, "app.code.replace"),
              width=replace_width,
              height=@chrome.FIELD_HEIGHT,
            ),
            chip(
              text(t, "app.code.replace"),
              total > 0 && model.code_ui.find_current >= 0,
              FindReplaceCurrent,
              @chrome.text_estimate_width(text(t, "app.code.replace")) + 20.0,
            ),
            chip(
              text(t, "app.code.replace.all"),
              total > 0,
              FindReplaceAll,
              @chrome.text_estimate_width(text(t, "app.code.replace.all")) +
              20.0,
            ),
            @views.spacer(min_length=6.0, weight=1.0),
          ],
          (width - 16.0).max(160.0),
          6.0,
          Center,
        ),
        width=(width - 16.0).max(160.0),
        height=30.0,
        padding=0.0,
      ),
    )
  }
  let replace_extra = if model.code_ui.find_replace_open { 34.0 } else { 0.0 }
  @views.container(
    @views.column(rows, spacing=2.0),
    background=@chrome.ide_panel(),
    width~,
    height=34.0 + replace_extra,
    padding=0.0,
  )
}

///|
/// .md 预览视图（H7）：momark 引擎的阅读级渲染（markdown_viewer——
/// 段落换行/标题/列表/代码/链接；数学与 Mermaid 明确不支持，
/// 未支持的语法按原文诚实呈现）。高度 = 内容估算与视口取大。
fn markdown_preview_view(
  source : String,
  width : Double,
  viewport : Double,
) -> @moui.View[Msg] {
  let font = @text.FontSpec::new(size=13.0)
  let content_height = @md.markdown_content_height(
    content=source,
    width~,
    font~,
  ).max(viewport)
  @moui_richtext.markdown_viewer(
    source~,
    size=@geometry.Size::new(width~, height=content_height),
    font~,
    foreground=@chrome.ide_text(),
    background=@graphics.Brush::solid(@chrome.ide_editor_background()),
    corner_radius=0.0,
  )
}
