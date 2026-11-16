///|
/// 全文搜索面板（G4 F3,底栏 BtSearch 页签体）：查询输入 + 搜索按钮 +
/// 命中列表（点击跳转 = 切到代码工作区并打开该文件）。

///|
pub fn search_pane(
  model : Model,
  t : @i18n.Translator,
  width : Double,
  height : Double,
) -> @moui.View[Msg] {
  let input_row = @views.row(
    [
      @views.text_field(
        model.project_state.search_query,
        on_input=value => ProjectOp(@proj.SetSearchQuery(value)),
        width=(width - 130.0).max(80.0),
        height=24.0,
      ),
      foot_chip(
        text(t, "app.search.run"),
        @chrome.text_estimate_width(text(t, "app.search.run")) + 24.0,
        model.search_busy,
        SearchRun,
      ),
    ],
    spacing=8.0,
    align=Center,
  )
  // 搜索选项（H6）：大小写 / 正则 / 整词 三个开关芯片 + 替换行。
  // 开关即重跑（SearchRun 由用户再点，选项本身只改草稿）。
  let option_chip = fn(
    label_key : String,
    selected : Bool,
    toggle : Msg,
  ) -> @moui.View[Msg] {
    let label = text(t, label_key)
    let w = @chrome.text_estimate_width(label) + 18.0
    @views.container(
      @views.center(
        @views.text(
          label,
          theme=@chrome.studio_theme(),
          role=Caption,
          width=(w - 8.0).max(16.0),
          height=14.0,
        ).foreground(
          if selected {
            @chrome.ide_accent()
          } else {
            @chrome.ide_text_faint()
          },
        ),
        width~,
        height=20.0,
      ),
      background=if selected {
        @chrome.ide_selection()
      } else {
        @chrome.ide_panel_alt()
      },
      corner_radius=4.0,
      width~,
      height=20.0,
      padding=0.0,
    ).on_tap(toggle)
  }
  let options_row = @views.row(
    [
      option_chip(
        "app.search.case",
        model.project_state.search_match_case,
        ProjectOp(
          @proj.SetSearchMatchCase(!model.project_state.search_match_case),
        ),
      ),
      option_chip(
        "app.search.regex",
        model.project_state.search_use_regex,
        ProjectOp(
          @proj.SetSearchUseRegex(!model.project_state.search_use_regex),
        ),
      ),
      option_chip(
        "app.search.word",
        model.project_state.search_whole_word,
        ProjectOp(
          @proj.SetSearchWholeWord(!model.project_state.search_whole_word),
        ),
      ),
      @views.text_field(
        model.project_state.search_replace,
        on_input=value => ProjectOp(@proj.SetSearchReplace(value)),
        placeholder=text(t, "app.search.replace.all"),
        width=(width * 0.32).max(100.0),
        height=22.0,
      ),
      foot_chip(
        text(t, "app.search.replace.all"),
        @chrome.text_estimate_width(text(t, "app.search.replace.all")) + 24.0,
        model.search_busy,
        ReplaceAllRun,
      ),
      @views.spacer(min_length=6.0, weight=1.0),
    ],
    spacing=6.0,
    align=Center,
  )
  let hit_rows : Array[@moui.View[Msg]] = []
  for hit in model.search_hits {
    let rel = hit.rel
    let label = "\{rel}:\{hit.line}"
    hit_rows.push(
      @views.container(
        @views.column(
          [
            @views.text(
              @chrome.fit_label(label, (width - 40.0).max(60.0)),
              theme=@chrome.studio_theme(),
              role=Mono,
              width=(width - 40.0).max(60.0),
              height=14.0,
              align=TextStart,
            ).foreground(@chrome.ide_accent()),
            @views.text(
              @chrome.fit_label(hit.preview, (width - 40.0).max(60.0)),
              theme=@chrome.studio_theme(),
              width=(width - 40.0).max(60.0),
              height=14.0,
              align=TextStart,
            ).foreground(@chrome.ide_text()),
          ],
          spacing=1.0,
        ),
        width~,
        height=32.0,
        padding=0.0,
      ).on_tap(SearchHitClicked(rel)),
    )
  }
  let body : @moui.View[Msg] = if model.search_busy {
    @views.text(
      text(t, "app.search.running"),
      theme=@chrome.studio_theme(),
      width=(width - 24.0).max(60.0),
      height=18.0,
      align=TextStart,
    ).foreground(@chrome.ide_text_faint())
  } else if model.search_hits.is_empty() {
    @views.text(
      text(t, "app.search.empty"),
      theme=@chrome.studio_theme(),
      width=(width - 24.0).max(60.0),
      height=18.0,
      align=TextStart,
    ).foreground(@chrome.ide_text_faint())
  } else {
    @views.scroll_view(
      @views.column(hit_rows, spacing=0.0),
      width=(width - 12.0).max(80.0),
      height=(height - 40.0).max(60.0),
      shows_indicator=true,
    )
  }
  @views.container(
    @views.column([input_row, options_row, body], spacing=6.0),
    background=@chrome.ide_editor_background(),
    width~,
    height~,
    padding=0.0,
  )
}
