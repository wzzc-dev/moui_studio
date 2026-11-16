///|
/// 代码编辑器域 UI 状态切片（S5g 状态切片，ADR 0038/0039/0041）：
/// 受控代码编辑面的光标/选区/滚动、补全弹层的候选词与开关。
///
/// 纯界面瞬态，零副作用、零 IR/代码草稿真源触碰。编辑代码（EditCode）、
/// 采纳补全（ApplyCompletion）、触发补全/跳转声明（需读 code_draft/program
/// 计算）、IR 路径高亮/悬停（跨域共享）仍住壳——它们要么改文档真源，要么
/// 读跨域真相；触发补全由壳算完候选后经 `SetCompletions` 回写本切片。
pub(all) struct CodeUiState {
  /// 受控编辑器回传的光标/选区（切换 tab 恢复，不串台）。
  mut caret : Int32
  mut selection : @core.TextRange?
  /// 「行号槽 / IR 竖尺 ↔ 编辑面」同步滚动的唯一事实。
  mut scroll : @geometry.Point
  /// 补全弹层候选（结构化：label/insert_text/detail，由壳
  /// TriggerCompletion 计算后回写）。
  mut completions : Array[@code_editor.CodeCompletionItem]
  /// 补全弹层是否展开。
  mut completion_open : Bool
  /// 键盘导航的选中下标（↑↓ 移动，Enter/Tab 采纳）。
  mut completion_selected : Int32
  /// 文件内查找/替换（切片 H2）：查找条开合、查询/替换草稿、当前命中
  /// 游标（-1 = 无命中）。匹配集由壳按 code_draft 现算，这里只存游标。
  mut find_open : Bool
  mut find_replace_open : Bool
  mut find_query : String
  mut find_replace : String
  mut find_current : Int32
}

///|
pub fn CodeUiState::new() -> CodeUiState {
  {
    caret: 0,
    selection: None,
    scroll: @geometry.Point::new(x=0.0, y=0.0),
    completions: [],
    completion_open: false,
    completion_selected: 0,
    find_open: false,
    find_replace_open: false,
    find_query: "",
    find_replace: "",
    find_current: -1,
  }
}

///|
/// 代码编辑器 UI 域消息：只承载纯界面态。
pub(all) enum CodeUiMsg {
  CaretMoved(Int32, @core.TextRange?)
  Scrolled(Double)
  DismissCompletion
  /// 内部回写：壳 TriggerCompletion 算完候选后落进切片（选中归 0）。
  SetCompletions(Array[@code_editor.CodeCompletionItem])
  /// 键盘导航移动选中（带符号步长，边界夹取）。
  CompletionMove(Int32)
  /// 采纳补全后的 UI 结果：推进光标、清选区、关弹层（代码草稿由壳回写）。
  ApplyCompletion(Int32)
  /// 跳到声明/问题行的 UI 结果：钉光标、清选区、滚动对齐（目标由壳算）。
  GoToLine(Int32, Double)
  // ── 文件内查找/替换（H2）────────────────────────────────────
  /// ⌘F 打开查找条：query 由壳从选区种子（无选区 = 空串）。
  FindOpened(String)
  /// 关闭查找条（Esc / ✕）：替换行一并收起。
  FindClosed
  /// 查询草稿变更：游标归零（命中集由壳按新查询现算）。
  FindQuerySet(String)
  /// 替换草稿变更。
  FindReplaceSet(String)
  /// 展开/收起替换行。
  FindReplaceRow(Bool)
  /// 游标回写（壳算完下一个/上一个命中后）。
  FindCurrentSet(Int32)
  /// 命中定位的 UI 结果：钉选区（= 命中区间）并把滚动对到该行。
  FindSelection(Int32, Int32, Double)
}

///|
/// 代码 UI 切片 update：纯状态转移，零副作用。
pub fn update_code_ui(
  state : CodeUiState,
  msg : CodeUiMsg,
) -> (CodeUiState, @moui.Effect[CodeUiMsg]) {
  let none = @moui.Effect::none()
  match msg {
    CaretMoved(caret, selection) => ({ ..state, caret, selection, }, none)
    Scrolled(y) => ({ ..state, scroll: @geometry.Point::new(x=0.0, y~), }, none)
    DismissCompletion =>
      ({ ..state, completion_open: false, completion_selected: 0, }, none)
    SetCompletions(candidates) =>
      (
        {
          ..state,
          completions: candidates,
          completion_open: true,
          completion_selected: 0,
        },
        none,
      )
    CompletionMove(delta) => {
      let total = state.completions.length()
      if total == 0 {
        (state, none)
      } else {
        let moved = (state.completion_selected + delta).clamp(
          min=0,
          max=total - 1,
        )
        ({ ..state, completion_selected: moved, }, none)
      }
    }
    ApplyCompletion(caret) =>
      ({ ..state, caret, selection: None, completion_open: false, }, none)
    GoToLine(caret, scroll_y) =>
      (
        {
          ..state,
          caret,
          selection: None,
          scroll: @geometry.Point::new(x=0.0, y=scroll_y),
        },
        none,
      )
    FindOpened(seed) =>
      ({ ..state, find_open: true, find_query: seed, find_current: -1, }, none)
    FindClosed =>
      ({ ..state, find_open: false, find_replace_open: false, }, none)
    FindQuerySet(query) =>
      ({ ..state, find_query: query, find_current: -1, }, none)
    FindReplaceSet(text) => ({ ..state, find_replace: text, }, none)
    FindReplaceRow(open) => ({ ..state, find_replace_open: open, }, none)
    FindCurrentSet(index) => ({ ..state, find_current: index, }, none)
    FindSelection(start, end, scroll_y) =>
      (
        {
          ..state,
          caret: end,
          selection: Some({ start, end, }),
          scroll: @geometry.Point::new(x=0.0, y=scroll_y),
        },
        none,
      )
  }
}

///|
/// 代码 UI 域 Feature：view 域刻意 abort（视图由壳组装，与 ai/blocks/project
/// 同口径）。
pub fn code_ui_feature() -> @moui.Feature[CodeUiState, CodeUiMsg] {
  @moui.Feature::new(
    init=() => (CodeUiState::new(), @moui.Effect::none()),
    update=fn(state, message) { update_code_ui(state, message) },
    view=_state => abort("code ui views are composed by the parent shell"),
  )
}
