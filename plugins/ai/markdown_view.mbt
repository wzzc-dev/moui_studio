///|
/// Markdown 块模型 → Studio 视图（M4）：AI 会话卡的 body 用块模型渲染。
///
/// v2 口径（Winc/momark 参考后的阅读体验升级）：
/// - **段落按宿主宽换行**——v1 把一段渲染成单行（超出即裁），AI 稍长的
///   回复在窄栏里读不全。现在贪心折行（估宽与壳内其他文本同一套
///   `text_estimate_width` 口径），行内片段逐行重排；显式 `\n`（软换行）
///   照用户的断行位置强制换行。
/// - **列表带标记**——无序 `•`、有序 `1.` 序号（v1 与段落外观无差别）。
/// - **引用块**——左缘强调条 + 缩进暗色文本（解析器新增 MbBlockquote）。
/// - **表格**——表头底色 + 发丝线分行（解析器新增 MbTable，管道表）。
/// - 行内代码 = 胶囊（底 + 圆角 + 强调色字）；代码块 = Mono 行列 +
///   编辑器底色；`on_copy_code` 非空时代码块带**语言标签 + 复制钮**
///   （块级复制：一次回复产多块代码时，整卡复制会把叙述一起拷走）。

///|
pub fn[Msg] markdown_blocks_view(
  blocks : Array[@markdown.MarkdownBlock],
  width : Double,
  t : @i18n.Translator,
  on_copy_code~ : ((Int32) -> Msg)? = None,
) -> @moui.View[Msg] {
  let rows : Array[@moui.View[Msg]] = []
  // 代码块序号（复制钮按块下标回调；markdown 里代码块的顺序即下标）
  let mut code_index = 0
  let t_default_label = t.translate("app.ai.code.lang_default")
  let t_copy_label = t.translate("app.ai.action.copy_code")
  for block in blocks {
    match block {
      MbHeading(level, text) => {
        let height = match level {
          1 => 28.0
          2 => 24.0
          _ => 20.0
        }
        rows.push(
          @views.text(
            text,
            theme=@chrome.studio_theme(),
            role=if level == 1 { Title } else { Subtitle },
            width=(width - 16.0).max(60.0),
            height~,
          ).foreground(@chrome.ide_text()),
        )
      }
      MbParagraph(pieces) => rows.push(markdown_paragraph_view(pieces, width))
      MbBulletList(items) =>
        for item in items {
          rows.push(markdown_list_row(item, width, None))
        }
      MbOrderedList(items) =>
        for index, item in items {
          rows.push(markdown_list_row(item, width, Some(index + 1)))
        }
      MbBlockquote(lines) => {
        // 引用块：左缘 3pt 强调条 + 缩进暗色段落（逐行换行）
        let quote_rows : Array[@moui.View[Msg]] = []
        for line in lines {
          quote_rows.push(
            markdown_paragraph_view(line, (width - 15.0).max(60.0), muted=true),
          )
        }
        let quote_height = (quote_rows.length().to_double() * 20.0).max(18.0)
        rows.push(
          @views.row(
            [
              @views.container(
                @views.text("", width=1.0, height=1.0),
                background=@chrome.ide_accent(),
                corner_radius=1.5,
                width=3.0,
                height=quote_height,
                padding=0.0,
              ),
              @views.column(quote_rows, spacing=2.0),
            ],
            spacing=12.0,
            align=Start,
          ).frame(width~),
        )
      }
      MbTable(table) => rows.push(markdown_table_view(table, width))
      MbCodeBlock(lang, code) => {
        let lines = @code.split_line_texts(code)
        let inner = (width - 24.0).max(60.0)
        // **语言标签行**：``` 后面的语言名（空 = `app.ai.code.lang_default`）。
        // 复制钮在这一行的右端——与语言标签同行的理由是「这个钮作用于
        // 下面这一整块」，分两行会让它看起来作用于别的东西。
        let label = if lang == "" { t_default_label } else { lang }
        let label_row : Array[@moui.View[Msg]] = [
          @views.text(
            @chrome.fit_label(label, inner * 0.6),
            theme=@chrome.studio_theme(),
            role=Caption,
            width=(inner * 0.6).max(40.0),
            height=14.0,
            align=TextStart,
          ).foreground(@chrome.ide_text_faint()),
          @views.spacer(min_length=6.0, weight=1.0),
        ]
        match on_copy_code {
          Some(copy) =>
            label_row.push(
              @chrome.action_chip(
                t_copy_label,
                copy(code_index),
                @chrome.Ghost,
                16.0,
              ),
            )
          None => ()
        }
        rows.push(
          @views.container(
            @chrome.fill_row(label_row, inner, 4.0, Center),
            background=@chrome.ide_panel_alt(),
            corner_radius=4.0,
            width~,
            height=18.0,
            padding=0.0,
          ),
        )
        for line in lines {
          rows.push(
            @views.container(
              @views.padding_edges(
                @views.text(
                  if line == "" {
                    " "
                  } else {
                    // **每行截断**：`@views.text` 的宽是最小值，长行会自己
                    // 长宽越过裁剪区（与 `@chrome.diff_row` 同纪律）。
                    @chrome.fit_label(line, inner)
                  },
                  theme=@chrome.studio_theme(),
                  role=Mono,
                  width=inner,
                  height=16.0,
                  align=TextStart,
                ).foreground(@chrome.code_plain_color()),
                left=8.0,
                right=8.0,
              ),
              background=@chrome.ide_editor_background(),
              width~,
              height=24.0,
              padding=0.0,
            ),
          )
        }
        code_index = code_index + 1
      }
      MbRule => rows.push(@chrome.hairline())
    }
  }
  @views.column(rows, spacing=4.0)
}

///|
/// 列表行：标记（`•` 或 `N.`）+ 换行段落（悬挂缩进）。
fn[Msg] markdown_list_row(
  item : Array[@markdown.MarkdownInline],
  width : Double,
  number : Int32?,
) -> @moui.View[Msg] {
  let marker = match number {
    Some(value) => "\{value}."
    None => "•"
  }
  let marker_w = 16.0
  @views.row(
    [
      @views.text(
        marker,
        theme=@chrome.studio_theme(),
        role=if number is Some(_) { Body } else { Subtitle },
        width=marker_w,
        height=18.0,
        align=TextEnd,
      ).foreground(@chrome.ide_text_faint()),
      markdown_paragraph_view(item, (width - marker_w - 6.0).max(60.0)),
    ],
    spacing=6.0,
    align=Start,
  ).frame(width~)
}

///|
/// 表格：第一行是表头（面板底 + 加粗），数据行以发丝线分隔。
/// 列宽均分（每列下限 48）；单元格单行、超出截断——转录取景窄，
/// 宽表本来就放不下，诚实截断比溢出压列好。
fn[Msg] markdown_table_view(
  source_rows : Array[Array[Array[@markdown.MarkdownInline]]],
  width : Double,
) -> @moui.View[Msg] {
  if source_rows.length() == 0 {
    return @views.empty()
  }
  let columns = source_rows[0].length().max(1)
  let cell_w = ((width - 16.0) / columns.to_double()).max(48.0)
  let grid_w = cell_w * columns.to_double()
  let table_rows : Array[@moui.View[Msg]] = []
  for index, row in source_rows {
    let cells : Array[@moui.View[Msg]] = []
    for cell in row {
      cells.push(markdown_cell_view(cell, cell_w, header=index == 0))
    }
    table_rows.push(
      @views.container(
        @views.row(cells, spacing=0.0, align=Center).frame(
          width=grid_w,
          height=24.0,
        ),
        background=if index == 0 {
          @chrome.ide_panel_alt()
        } else {
          @chrome.ide_panel()
        },
        width~,
        height=24.0,
        padding=0.0,
      ),
    )
    if index == 0 {
      table_rows.push(@chrome.hairline())
    }
  }
  @views.container(
    @views.column(table_rows, spacing=0.0).frame(width=grid_w),
    corner_radius=4.0,
    width~,
    padding=0.0,
  )
}

///|
/// 表格单元格：单行，片段着色保留（粗体/行内代码），超出列宽截断。
fn[Msg] markdown_cell_view(
  pieces : Array[@markdown.MarkdownInline],
  width : Double,
  header~ : Bool,
) -> @moui.View[Msg] {
  let inner = (width - 12.0).max(32.0)
  let parts : Array[String] = []
  let colors : Array[@graphics.Color] = []
  for piece in pieces {
    let piece_text = match piece {
      MiText(text) => text
      MiBold(text) => text
      MiItalic(text) => text
      MiCode(text) => text
    }
    parts.push(piece_text)
    colors.push(
      match piece {
        MiBold(_) => @chrome.ide_text()
        MiItalic(_) => @chrome.ide_text_muted()
        MiCode(_) => @chrome.ide_accent()
        MiText(_) => @chrome.ide_text()
      },
    )
  }
  // 单元格内多片段按估宽占比截到 inner（fit_label 只收单串——这里把
  // 片段串接后统一截断，样式保留首片段的颜色；表格单元格里丢样式
  // 尾部可接受，溢出压列不可接受）
  let joined = concat_strings(parts)
  let color = if colors.length() > 0 { colors[0] } else { @chrome.ide_text() }
  @views.container(
    @views.padding_edges(
      @views.text(
        @chrome.fit_label(joined, inner),
        theme=@chrome.studio_theme(),
        role=if header { Body } else { Body },
        width=inner,
        height=16.0,
        align=TextStart,
      ).foreground(if header { @chrome.ide_text() } else { color }),
      left=6.0,
      right=6.0,
    ),
    width~,
    height=24.0,
    padding=0.0,
  )
}

///|
fn concat_strings(parts : Array[String]) -> String {
  let buf = StringBuilder()
  for part in parts {
    buf.write_string(part)
  }
  buf.to_string()
}

///|
/// 段落：贪心折行成多行（每行 18pt，行距 2）。
/// `muted=true` 用于引用块（整体降一档亮度）。
fn[Msg] markdown_paragraph_view(
  pieces : Array[@markdown.MarkdownInline],
  width : Double,
  muted~ : Bool = false,
) -> @moui.View[Msg] {
  let lines = markdown_wrap_lines(pieces, width)
  let rows : Array[@moui.View[Msg]] = []
  for line in lines {
    rows.push(markdown_line_row(line, muted~))
  }
  if rows.length() == 0 {
    rows.push(markdown_line_row([], muted~))
  }
  @views.column(rows, spacing=2.0).frame(width~)
}

///|
/// 单行渲染：相邻片段视图（估宽）。空行画 1 个空格占位（保行高）。
fn[Msg] markdown_line_row(
  pieces : Array[@markdown.MarkdownInline],
  muted~ : Bool = false,
) -> @moui.View[Msg] {
  let cells : Array[@moui.View[Msg]] = []
  if pieces.length() == 0 {
    pieces.push(MiText(" "))
  }
  for piece in pieces {
    let text = match piece {
      MiText(text) => text
      MiBold(text) => text
      MiItalic(text) => text
      MiCode(text) => text
    }
    let base_color = match piece {
      MiBold(_) => @chrome.ide_text()
      MiItalic(_) => @chrome.ide_text_muted()
      MiCode(_) => @chrome.ide_accent()
      MiText(_) => @chrome.ide_text()
    }
    let color = if muted { @chrome.ide_text_muted() } else { base_color }
    let piece_width = @chrome.text_estimate_width(text).max(4.0)
    match piece {
      // 胶囊：底 + 圆角 + 左右各 4pt 内垫（高度与同行文本齐：18）。
      // 宽度按估宽 + 8（内垫）+ 2（圆角处的视觉余量）算——与
      // `@chrome.text_chip` 同口径，不另立一个宽度公式。
      MiCode(_) =>
        cells.push(
          @views.container(
            @views.center(
              @views.text(
                text,
                theme=@chrome.studio_theme(),
                role=Mono,
                width=piece_width,
                height=14.0,
                align=TextCenter,
              ).foreground(color),
              width=piece_width + 8.0,
              height=18.0,
            ),
            background=@chrome.ide_panel_alt(),
            corner_radius=4.0,
            width=piece_width + 10.0,
            height=18.0,
            padding=0.0,
          ),
        )
      _ =>
        cells.push(
          @views.text(
            text,
            theme=@chrome.studio_theme(),
            role=Body,
            width=piece_width,
            height=18.0,
            align=TextStart,
          ).foreground(color),
        )
    }
  }
  @views.row(cells, spacing=0.0, align=Center).frame(height=18.0)
}

///|
/// 折行原子：一个不可分的渲染单元（词 / 行内代码 / 强制换行）。
priv struct WrapAtom {
  piece : @markdown.MarkdownInline
  /// 估宽（含内垫；MiCode 已含胶囊底宽）
  width : Double
  /// 强制换行（源里的 `\n` 软换行——照用户的断行位置断）
  br : Bool
}

///|
/// 贪心折行：把行内片段切成不可分原子（词 / 行内代码 / `\n`），
/// 逐个装进宽度 `width` 的行。超长原子独占一行（交给外层裁剪）。
fn markdown_wrap_lines(
  pieces : Array[@markdown.MarkdownInline],
  width : Double,
) -> Array[Array[@markdown.MarkdownInline]] {
  let atoms : Array[WrapAtom] = []
  for piece in pieces {
    match piece {
      MiText(text) =>
        // `\n` = 段内软换行（解析器合并连续行时插入）——拆段
        for segment in split_on_newline(text) {
          match segment {
            Some("\n") =>
              atoms.push({ piece: MiText(""), width: 0.0, br: true, })
            Some(seg) => push_text_atoms(atoms, seg, kind=0)
            None => ()
          }
        }
      MiBold(text) => push_text_atoms(atoms, text, kind=1)
      MiItalic(text) => push_text_atoms(atoms, text, kind=2)
      MiCode(text) =>
        atoms.push({
          piece: MiCode(text),
          width: @chrome.text_estimate_width(text).max(4.0) + 10.0,
          br: false,
        })
    }
  }
  let lines : Array[Array[@markdown.MarkdownInline]] = []
  let current : Array[@markdown.MarkdownInline] = []
  let mut used = 0.0
  for atom in atoms {
    if atom.br {
      lines.push(current.copy())
      current.clear()
      used = 0.0
      continue
    }
    if used > 0.0 && used + atom.width > width {
      lines.push(current.copy())
      current.clear()
      used = 0.0
    }
    current.push(atom.piece)
    used = used + atom.width
  }
  lines.push(current.copy())
  lines
}

///|
/// 把一段文本按空白切成词原子（MiText/MiBold/MiItalic 共用）。
/// 全是空白的段（词间空格）作为带空格的文本原子保留——行内排版的
/// 词距靠它，折叠时它可断行。
fn push_text_atoms(
  atoms : Array[WrapAtom],
  raw : String,
  kind~ : Int32,
) -> Unit {
  let piece_of = fn(value : String) -> @markdown.MarkdownInline {
    match kind {
      1 => MiBold(value)
      2 => MiItalic(value)
      _ => MiText(value)
    }
  }
  // 按空格切：词保留，空格并入前词尾（宽度算入，断行点落在空格上）
  let buf = StringBuilder()
  for c in raw {
    if c == ' ' {
      buf.write_char(c)
      let word = buf.to_string()
      buf.reset()
      if word != "" {
        atoms.push({
          piece: piece_of(word),
          width: @chrome.text_estimate_width(word).max(2.0),
          br: false,
        })
      }
    } else {
      buf.write_char(c)
    }
  }
  let tail = buf.to_string()
  if tail != "" {
    atoms.push({
      piece: piece_of(tail),
      width: @chrome.text_estimate_width(tail).max(2.0),
      br: false,
    })
  }
}

///|
/// 按 `\n` 切段：返回 Some("\n") 表示换行点，Some(text) 为普通段。
fn split_on_newline(text : String) -> Array[String?] {
  let segments : Array[String?] = []
  let buf = StringBuilder()
  for c in text {
    if c == '\n' {
      let seg = buf.to_string()
      buf.reset()
      if seg != "" {
        segments.push(Some(seg))
      }
      segments.push(Some("\n"))
    } else {
      buf.write_char(c)
    }
  }
  let tail = buf.to_string()
  if tail != "" {
    segments.push(Some(tail))
  }
  segments
}
